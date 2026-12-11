import SwiftUI
import AVFoundation
import AVKit
import UserNotifications

/// Sonderdesign für besondere Tage. Was es zeigt (Symbol, Farben, Akzent, Zeitraum), bestimmt
/// allein der Server unter /api/special. Ohne Eintrag dort sieht die App aus wie immer.
/// Der letzte Stand wird bis zu seinem Ende gemerkt, damit er beim Start sofort da ist.
struct SpecialLook: Codable, Equatable {
    var symbol: String?      // SF Symbol, das über die App schwebt
    var colors: [String]?    // Farben dafür (#rrggbb)
    var accent: String?      // ersetzt die Akzentfarbe
    var count: Int?          // wie viele gleichzeitig
    var burst: String?       // Symbol für den kleinen Ausbruch bei Play und Liken
    var rain: Bool?          // beim Öffnen einmal viele auf einmal
    var taps: Bool?          // jedes Tippen irgendwo lässt `burst` sprühen (über allem, auch über Blättern)
}

/// Große Karte oben auf der Startseite (z.B. eine Playlist für den Tag).
struct SpecialCard: Codable, Equatable {
    var title: String?
    var sub: String?
    var kicker: String?      // kleine Zeile über dem Titel
    var uri: String?
    var image: String?
    var autoplay: Bool?      // Antippen öffnet die Playlist und spielt sie ab Song 1
}

/// Nachricht, die einmal beim Öffnen erscheint.
struct SpecialMessage: Codable, Equatable {
    var title: String?
    var text: String?
    var button: String?      // spielt `uri`
    var uri: String?
}

/// Einblendung ab Uhrzeit `at` (Unix-Zeit); Antippen spielt das Video.
struct SpecialNotice: Codable, Equatable {
    var at: Double?
    var title: String?
    var text: String?
    var video: String?
}

/// Vorspann beim Öffnen: Raketen steigen auf und zerfallen zur Form `form` (SF Symbol), dann blendet
/// `image` ein. Antippen zeigt die Zeit seit `since` (Jahre, Monate, Tage, alle Tage) und einen Vergleich,
/// nochmal Antippen öffnet `uri` (mit `autoplay` spielt sie ab Song 1, wenn gerade nichts läuft).
/// Kommt beim Start und beim Zurückkehren in die App, frühestens alle `again_min` Minuten.
struct SpecialIntro: Codable, Equatable {
    var image: String?
    var since: Double?
    var title: String?
    var since_text: String?
    var form: String?
    var colors: [String]?
    var compare: [String]?
    var uri: String?
    var autoplay: Bool?
    var again_min: Int?
    var images: [String]?    // mehrere Fotos nacheinander (sonst `image`)
    var video: String?       // läuft am Ende, danach die Playlist
    var brief: [String]?     // nach dem Video Zeile für Zeile, die letzte ist der Gruß
}

struct SpecialResponse: Codable {
    var id: String?
    var end: Double?
    var probe: Double?       // Probelauf (Admin): „gesehen“ zählt getrennt vom echten Tag
    var app: SpecialLook?
    var greeting: String?    // ersetzt die Begrüßung auf der Startseite
    var card: SpecialCard?
    var message: SpecialMessage?
    var notice: SpecialNotice?
    var intro: SpecialIntro?
}

/// Ein Ausbruch: wann und von wo (Bildschirm-Koordinaten). Ohne Ort: unten Mitte.
struct SpecialBurst: Equatable, Sendable {
    let start: Date
    let at: CGPoint?
}

@MainActor
final class SpecialTheme: ObservableObject {
    static let shared = SpecialTheme()

    @Published private(set) var id = ""
    private var probe: Double = 0
    @Published private(set) var look = SpecialLook()
    @Published private(set) var bursts: [SpecialBurst] = []
    @Published private(set) var card: SpecialCard?
    @Published private(set) var greeting: String?
    // Einmalige Dinge. Was schon gezeigt wurde, merkt sich der Server und zusätzlich das Gerät,
    // damit der gemerkte Stand es nach einem Neustart nicht noch einmal zeigt.
    @Published private(set) var message: SpecialMessage?
    @Published private(set) var notice: SpecialNotice?
    @Published private(set) var noticeDue = false       // Uhrzeit erreicht -> Einblendung zeigen
    @Published var videoOpen = false
    @Published private(set) var intro: SpecialIntro?
    @Published private(set) var introOffen = false
    private var introBeimStart = false
    private let introKey = "specialIntroZeit"
    @Published private(set) var videoPath: String?      // Video, das gerade offen ist
    /// Das offene Video gehört zum Vorspann (nicht zur Einblendung): Ende zählt nicht als „gesehen“
    private(set) var introVideoLaeuft = false
    private var noticeTask: Task<Void, Never>?
    private var api: APIClient?
    private let seenKey = "specialSeen"
    nonisolated static let noticeID = "special-notice"
    /// Wann der Regen beim Öffnen begann (einmal je Sonderdesign und App-Start).
    private(set) var rainStart: Date?
    private var rainFor = ""
    private var end: Double = 0
    private var loop: Task<Void, Never>?
    private let key = "specialTheme"

    var active: Bool { !id.isEmpty }

    private init() {
        if let d = UserDefaults.standard.data(forKey: key),
           let r = try? JSONDecoder().decode(SpecialResponse.self, from: d) { apply(r) }
    }

    /// Beim Start, alle 5 Minuten und pünktlich zum Ende nachfragen.
    func start(api: APIClient) {
        self.api = api
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh(api)
                let wait = self?.nextWait() ?? 300
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            }
        }
    }

    func refresh(_ api: APIClient) async {
        if active, Date().timeIntervalSince1970 >= end { apply(nil) }
        guard let r = await api.special() else { return }   // Netzfehler: Stand behalten
        apply(r)
    }

    private func nextWait() -> Double {
        guard active else { return 300 }
        return min(300, max(1, end - Date().timeIntervalSince1970 + 0.5))
    }

    private func apply(_ r: SpecialResponse?) {
        guard let r, let rid = r.id, !rid.isEmpty, let e = r.end, e > Date().timeIntervalSince1970 else {
            Theme.accentOverride = nil
            if card != nil { card = nil }
            if greeting != nil { greeting = nil }
            if message != nil { message = nil }
            if notice != nil { notice = nil; scheduleNotice() }
            if intro != nil { intro = nil }
            if introOffen { introOffen = false }
            if active { look = SpecialLook(); id = "" }
            Task { @MainActor in SpecialTippen.shared.update(an: false) }
            end = 0
            UserDefaults.standard.removeObject(forKey: key)
            return
        }
        end = e
        probe = r.probe ?? 0
        let l = r.app ?? SpecialLook()
        // Erst die Farbe, dann die ID: Die ID baut die Oberfläche neu auf (siehe ContentView).
        Theme.accentOverride = l.accent.flatMap { Color(hexString: $0) }
        if look != l { look = l }
        if card != r.card { card = r.card }
        let g = r.greeting.flatMap { $0.isEmpty ? nil : $0 }
        if greeting != g { greeting = g }
        if id != rid { id = rid }
        if intro != r.intro { intro = r.intro }
        // Vorspann einmal je App-Start (auch wenn das Sonderdesign erst während der Nutzung beginnt),
        // sonst nur beim Zurückkehren in die App (appAktiv), nicht bei jeder Nachfrage alle 5 Minuten
        if intro != nil, !introBeimStart { introBeimStart = true; introPruefen() }
        // Erst nach dieser Runde: apply läuft auch beim Anlegen von SpecialTheme.shared (gemerkter Stand), und das
        // Fenster baut eine SpecialLayer, die SpecialTheme.shared braucht -> sonst Absturz bei jedem Start
        let tippen = l.taps == true
        Task { @MainActor in SpecialTippen.shared.update(an: tippen) }
        applyOnce(r)
        if let d = try? JSONEncoder().encode(r) { UserDefaults.standard.set(d, forKey: key) }
    }

    // MARK: Vorspann

    /// App kommt nach vorne: Vorspann, wenn der letzte länger als `again_min` her ist; Tippen-Fenster anlegen.
    func appAktiv() {
        SpecialTippen.shared.update(an: active && look.taps == true)
        introPruefen()
    }

    private func introPruefen() {
        guard active, let i = intro, !introOffen else { return }
        let d = UserDefaults.standard.dictionary(forKey: introKey) as? [String: Double] ?? [:]
        let pause = Double(max(1, i.again_min ?? 60)) * 60
        let jetzt = Date().timeIntervalSince1970
        guard jetzt - (d[seenID] ?? 0) >= pause else { return }
        introOffen = true
        UserDefaults.standard.set([seenID: jetzt], forKey: introKey)
    }

    func introSchliessen() { introOffen = false }

    // MARK: Nachricht, Einblendung mit Video

    /// Probelauf: eigener Schlüssel je Einschalten, damit er weder den echten Tag noch den nächsten Probelauf verdeckt
    private var seenID: String { probe > 0 ? "\(id)~\(Int(probe))" : id }

    private func seenHere(_ what: String) -> Bool {
        (UserDefaults.standard.stringArray(forKey: seenKey) ?? []).contains("\(seenID):\(what)")
    }

    private func markSeen(_ what: String) {
        var a = UserDefaults.standard.stringArray(forKey: seenKey) ?? []
        let k = "\(seenID):\(what)"
        guard !a.contains(k) else { return }
        a.append(k)
        UserDefaults.standard.set(Array(a.suffix(30)), forKey: seenKey)
        let api = self.api
        Task { await api?.specialSeen(what) }
    }

    private func applyOnce(_ r: SpecialResponse) {
        // Eine offene Nachricht bleibt stehen, bis sie geschlossen wird (der Server meldet sie
        // nach dem Anzeigen nicht mehr)
        if message == nil, let m = r.message, m.text?.isEmpty == false, !seenHere("message") { message = m }
        let n = (r.notice?.at != nil && !seenHere("notice")) ? r.notice : nil
        if notice != n { notice = n; scheduleNotice() }
    }

    /// Nachricht ist zu sehen -> gilt als gezeigt (auch wenn die App gleich danach beendet wird).
    func messageAppeared() { markSeen("message") }
    func closeMessage() { message = nil }

    /// Wecker auf die Uhrzeit der Einblendung, dazu eine Mitteilung für den Fall, dass die App
    /// dann zu ist (die Erlaubnis fragt die App schon beim ersten Start).
    private func scheduleNotice() {
        noticeTask?.cancel()
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.noticeID])
        guard let n = notice, let at = n.at else { noticeDue = false; return }
        let wait = at - Date().timeIntervalSince1970
        guard wait > 0 else { noticeDue = true; return }
        noticeDue = false
        let c = UNMutableNotificationContent()
        c.title = n.title ?? ""
        c.body = n.text ?? ""
        c.sound = .default
        center.add(UNNotificationRequest(identifier: Self.noticeID, content: c,
                                         trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(1, wait), repeats: false)))
        noticeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.noticeDue = true
        }
    }

    /// Einblendung oder Mitteilung angetippt: Video im Vollbild.
    func openVideo() {
        guard let v = notice?.video, !v.isEmpty else { return }
        noticeDue = true
        videoPath = v
        videoOpen = true
    }

    /// Video lief bis zum Ende -> die Einblendung verschwindet und kommt nicht wieder.
    /// Wird es vorher geschlossen, bleibt sie stehen.
    func videoFinished() {
        guard !introVideoLaeuft else { return }
        markSeen("notice")
        notice = nil
        scheduleNotice()
    }

    func videoClosed() { videoPath = nil; introVideoLaeuft = false }

    /// Video am Ende des Vorspanns im Vollbild.
    func openIntroVideo(_ v: String) {
        introVideoLaeuft = true
        videoPath = v
        videoOpen = true
    }

    /// Einmal je Sonderdesign: der Regen beim Öffnen.
    func takeRain() -> Date? {
        guard active, look.rain == true else { return nil }
        if rainFor != id { rainFor = id; rainStart = Date() }
        return rainStart
    }

    /// Symbole sprühen aus dem gedrückten Knopf (Play, Liken). `at` ist dessen Mitte in
    /// Bildschirm-Koordinaten. Ohne Sonderdesign passiert nichts.
    func celebrate(at: CGPoint? = nil) {
        guard active, look.burst != nil else { return }
        let now = Date()
        bursts = bursts.filter { now.timeIntervalSince($0.start) < 1.6 } + [SpecialBurst(start: now, at: at)]
    }
}

/// Die schwebenden Symbole. Fängt keine Berührungen ab und ist für VoiceOver unsichtbar.
struct SpecialLayer: View {
    var density: Double = 1
    var rain = false
    var floating = true      // schwebende Symbole und Regen
    var sprays = true        // Ausbrüche aus Knöpfen
    var oben = false         // das Fenster über allem (SpecialTippen)
    @ObservedObject private var special = SpecialTheme.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var rainStart: Date?
    @State private var origin: CGPoint = .zero   // eigene Lage auf dem Bildschirm

    var body: some View {
        if special.active, let symbol = special.look.symbol {
            let palette = (special.look.colors ?? []).compactMap { Color(hexString: $0) }
            let colors = palette.isEmpty ? [Theme.accent] : palette
            let burstSymbol = special.look.burst ?? symbol
            let scene = Setup(count: floating ? max(4, Int(Double(special.look.count ?? 14) * density)) : 0,
                              colors: colors.count, still: reduceMotion, rainStart: floating ? rainStart : nil,
                              bursts: sprays && (special.look.taps != true || oben) ? special.bursts : [], origin: origin)
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { tl in
                Canvas { ctx, size in
                    Self.draw(&ctx, size: size, now: tl.date, scene: scene)
                } symbols: {
                    // EINE Liste, deren IDs den Tags gleichen: Zwei ForEach mit denselben IDs
                    // (0, 1, 2 …) bringen CanvasSymbols zum Absturz (Simulator, 08.11.2026).
                    ForEach(symbolTags(colors.count), id: \.self) { tag in
                        Image(systemName: tag < 100 ? symbol : burstSymbol)
                            .font(.system(size: 40))
                            .foregroundStyle(colors[tag % 100])
                            .tag(tag)
                    }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onGeometryChange(for: CGPoint.self) { $0.frame(in: .global).origin } action: { origin = $0 }
            .onAppear { if rain && !reduceMotion { rainStart = special.takeRain() } }
        }
    }

    /// Tags 0… für die schwebenden Symbole, 100… für den Ausbruch, je eins pro Farbe.
    private func symbolTags(_ n: Int) -> [Int] { Array(0..<n) + Array(100..<(100 + n)) }

    struct Setup {
        let count: Int
        let colors: Int
        let still: Bool
        let rainStart: Date?
        let bursts: [SpecialBurst]
        let origin: CGPoint
    }

    /// Gleichmäßig verteilte Zufallszahl 0..<1, fest je Teilchen i und Eigenschaft k.
    nonisolated private static func rnd(_ i: Int, _ k: Int) -> Double {
        var x = UInt64(truncatingIfNeeded: i &* 73_856_093 ^ k &* 19_349_663) &+ 0x9E37_79B9_7F4A_7C15
        x = (x ^ (x >> 30)) &* 0xBF58_476D_1CE4_E5B9
        x = (x ^ (x >> 27)) &* 0x94D0_49BB_1331_11EB
        x ^= x >> 31
        return Double(x % 10_000) / 10_000
    }

    nonisolated private static func put(_ ctx: inout GraphicsContext, _ tag: Int, x: Double, y: Double, size: Double, angle: Double, alpha: Double) {
        guard alpha > 0.01, let img = ctx.resolveSymbol(id: tag) else { return }
        var c = ctx
        c.opacity = alpha
        c.translateBy(x: x, y: y)
        c.rotate(by: .radians(angle))
        c.scaleBy(x: size / 40, y: size / 40)
        c.draw(img, at: .zero)
    }

    nonisolated private static func draw(_ ctx: inout GraphicsContext, size: CGSize, now: Date, scene: Setup) {
        let w = size.width, h = size.height
        let t = scene.still ? 0 : now.timeIntervalSinceReferenceDate
        let n = scene.count, colors = scene.colors
        // Schweben: langsam nach oben, leicht hin und her
        for i in 0..<n {
            let s = 10 + rnd(i, 1) * 16
            let v = 14 + rnd(i, 2) * 22
            let phase = rnd(i, 3) * 6.283
            let span = h + 80
            let y = h + 40 - (t * v + rnd(i, 7) * span).truncatingRemainder(dividingBy: span)
            let x = rnd(i, 5) * w + sin(t * 0.6 + phase) * (8 + rnd(i, 4) * 24)
            put(&ctx, i % colors, x: x, y: y, size: s, angle: sin(t + phase) * 0.15, alpha: 0.3 + rnd(i, 6) * 0.25)
        }
        // Regen beim Öffnen
        if let r = scene.rainStart {
            let age = now.timeIntervalSince(r)
            if age < 6 {
                for i in 0..<(n * 3) {
                    let life = 3.2 + rnd(i, 11) * 2.3
                    guard age < life else { continue }
                    // Start ab dem unteren Drittel, damit sofort etwas zu sehen ist
                    let y = h * 0.7 + rnd(i, 12) * h * 0.8 - (140 + rnd(i, 13) * 140) * age
                    let x = rnd(i, 14) * w + (rnd(i, 15) - 0.5) * 40 * age
                    put(&ctx, i % colors, x: x, y: y, size: 12 + rnd(i, 16) * 18,
                        angle: (rnd(i, 17) - 0.5) * 0.8 + age * (rnd(i, 18) - 0.5), alpha: min(1, (1 - age / life) * 1.6) * 0.9)
                }
            }
        }
        // Ausbrüche: Symbole sprühen aus dem gedrückten Knopf, rundherum mit Zug nach oben,
        // dann fallen sie langsam und verblassen
        for (b, burst) in scene.bursts.enumerated() {
            let age = now.timeIntervalSince(burst.start)
            guard age >= 0, age < 1.5 else { continue }
            let cx = burst.at.map { $0.x - scene.origin.x } ?? w / 2
            let cy = burst.at.map { $0.y - scene.origin.y } ?? h * 0.8
            let count = burst.at == nil ? 10 : 20
            for i in 0..<count {
                let k = b * 53 + i
                let a = -Double.pi / 2 + (Double(i) / Double(count) - 0.5) * 2 * Double.pi * 0.92 + (rnd(k, 21) - 0.5) * 0.35
                let sp = 140 + rnd(k, 22) * 190
                let life = 1.0 + rnd(k, 25) * 0.5
                guard age < life else { continue }
                let x = cx + cos(a) * sp * age
                let y = cy + (sin(a) * sp - 90) * age + 260 * age * age
                let grow = min(1, age * 7)   // kommen klein aus dem Knopf und werden groß
                put(&ctx, 100 + i % colors, x: x, y: y, size: (10 + rnd(k, 23) * 14) * grow,
                    angle: (rnd(k, 24) - 0.5) * age * 5, alpha: min(1, (1 - age / life) * 2))
            }
        }
    }
}

/// Die Sonderkarte oben auf der Startseite: Antippen öffnet die Playlist, der Knopf spielt sie.
/// Mit `autoplay` spielt auch das Antippen der Karte ab Song 1.
struct SpecialCardView: View {
    let card: SpecialCard
    let uri: String
    @EnvironmentObject var app: AppState
    @Environment(\.playerRef) private var playerRef
    @State private var playCenter: CGPoint?
    @State private var starting = false

    var body: some View {
        NavigationLink(value: HomeItem(uri: uri, name: card.title ?? "", image: card.image, sub: card.sub, type: "playlist")) {
            HStack(spacing: 14) {
                Artwork(url: card.image, size: 92, corner: 10)
                    .shadow(color: .black.opacity(0.4), radius: 10, y: 4)
                VStack(alignment: .leading, spacing: 4) {
                    if let k = card.kicker, !k.isEmpty {
                        Text(k.uppercased()).font(.system(size: 11, weight: .bold)).tracking(1)
                            .foregroundStyle(.white.opacity(0.8))
                    }
                    Text(card.title ?? "").font(.system(size: 26, weight: .heavy)).foregroundStyle(.white)
                        .lineLimit(1).minimumScaleFactor(0.55)
                    if let s = card.sub, !s.isEmpty {
                        Text(s).font(.system(size: 13)).foregroundStyle(.white.opacity(0.85))
                            .lineLimit(2).multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 0)
                Color.clear.frame(width: 50, height: 50)   // Platz für den Play-Knopf
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LinearGradient(colors: [Theme.accent.opacity(0.55), Theme.elev],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.pressable)
        .simultaneousGesture(TapGesture().onEnded { if card.autoplay == true { play() } })
        .accessibilityIdentifier("home.specialCard")
        .overlay(alignment: .trailing) {
            Button { play() } label: {
                Image(systemName: "play.fill").font(.system(size: 19, weight: .bold)).foregroundStyle(.black)
                    .frame(width: 50, height: 50)
                    .background(Theme.accent, in: Circle())
                    .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
            }
            .buttonStyle(.pressable)
            .onGeometryChange(for: CGPoint.self) { CGPoint(x: $0.frame(in: .global).midX, y: $0.frame(in: .global).midY) } action: { playCenter = $0 }
            .padding(.trailing, 14)
            .accessibilityLabel("Abspielen")
            .accessibilityIdentifier("home.specialCard.play")
        }
    }

    private func play() {
        guard !starting, let player = playerRef else { return }
        starting = true
        SpecialTheme.shared.celebrate(at: playCenter)
        Task {
            defer { starting = false }
            if let r = try? await app.api.playlistTracks(uri), !r.tracks.isEmpty {
                player.play(tracks: r.tracks, startAt: 0, contextName: card.title ?? r.name ?? "", contextURI: uri)
            }
        }
    }
}

/// Nachricht beim Öffnen: abgedunkelter Hintergrund, Karte mit Text und Knöpfen.
struct SpecialMessageView: View {
    let message: SpecialMessage
    let close: () -> Void
    let play: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.6).ignoresSafeArea().onTapGesture(perform: close)
            VStack(alignment: .leading, spacing: 12) {
                if let t = message.title, !t.isEmpty {
                    Text(t).font(.system(size: 22, weight: .heavy))
                }
                // Kurzer Text so, langer Text scrollt
                ViewThatFits(in: .vertical) {
                    textView(message.text ?? "")
                    ScrollView { textView(message.text ?? "") }.frame(maxHeight: 380)
                }
                HStack(spacing: 10) {
                    Spacer(minLength: 0)
                    Button(action: close) {
                        Text("Schließen").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                            .padding(.horizontal, 18).padding(.vertical, 11)
                            .background(.white.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.pressable)
                    .accessibilityIdentifier("special.message.close")
                    if let b = message.button, !b.isEmpty, message.uri?.isEmpty == false {
                        Button(action: play) {
                            Text(b).font(.system(size: 15, weight: .bold)).foregroundStyle(.black)
                                .padding(.horizontal, 18).padding(.vertical, 11)
                                .background(Theme.accent, in: Capsule())
                        }
                        .buttonStyle(.pressable)
                        .accessibilityIdentifier("special.message.play")
                    }
                }
                .padding(.top, 8)
            }
            .foregroundStyle(.white)
            .padding(24)
            .frame(maxWidth: 440)
            .background(Color(white: 0.12), in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.08)))
            .shadow(color: .black.opacity(0.5), radius: 30, y: 12)
            .padding(20)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("special.message")
        }
    }

    private func textView(_ s: String) -> some View {
        Text(s).font(.system(size: 16)).foregroundStyle(.white.opacity(0.92))
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Anhang einer Playlist (bleibt nach dem Tag): Zeilen für Nachricht und Video über den Songs.
struct PlaylistAnhangView: View {
    let anhang: PlaylistAnhang
    @EnvironmentObject var app: AppState
    @Environment(\.playerRef) private var playerRef
    @State private var nachrichtOffen = false
    @State private var videoOffen = false
    @State private var weiterNachVideo = false

    var body: some View {
        VStack(spacing: 8) {
            if let m = anhang.message, m.text?.isEmpty == false {
                zeile("envelope.fill", m.title?.isEmpty == false ? m.title! : "Nachricht", "Nachricht") { nachrichtOffen = true }
                    .accessibilityIdentifier("playlist.anhang.message")
            }
            if let v = anhang.video, v.url?.isEmpty == false {
                zeile("play.rectangle.fill", v.title?.isEmpty == false ? v.title! : "Video", "Video") {
                    if let p = playerRef, p.isPlaying { weiterNachVideo = true; p.pause() }
                    videoOffen = true
                }
                .accessibilityIdentifier("playlist.anhang.video")
            }
        }
        .padding(.horizontal).padding(.bottom, 14)
        .fullScreenCover(isPresented: $nachrichtOffen) {
            SpecialMessageView(message: SpecialMessage(title: anhang.message?.title, text: anhang.message?.text),
                               close: { nachrichtOffen = false }, play: {})
                .presentationBackground(.clear)
        }
        .fullScreenCover(isPresented: $videoOffen, onDismiss: {
            if weiterNachVideo { playerRef?.resume(); weiterNachVideo = false }
        }) {
            if let s = anhang.video?.url, let u = app.api.absoluteURL(s) {
                SpecialVideoView(url: u) {}
            } else {
                Color.black.ignoresSafeArea()
            }
        }
    }

    private func zeile(_ symbol: String, _ titel: String, _ art: String, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.system(size: 17, weight: .semibold)).foregroundStyle(.black)
                    .frame(width: 40, height: 40)
                    .background(Theme.accent, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(titel).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                    Text(art).font(.system(size: 13)).foregroundStyle(Theme.sub)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.sub)
            }
            .padding(10)
            .background(Theme.elev, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.pressable)
    }
}

/// Einblendung oben: Antippen spielt das Video.
struct SpecialNoticeBanner: View {
    let notice: SpecialNotice
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: "play.fill").font(.system(size: 17, weight: .bold)).foregroundStyle(.black)
                    .frame(width: 46, height: 46)
                    .background(Theme.accent, in: Circle())
                    .scaleEffect(pulse ? 1.08 : 1)
                VStack(alignment: .leading, spacing: 3) {
                    if let t = notice.title, !t.isEmpty {
                        Text(t).font(.system(size: 16, weight: .heavy))
                    }
                    if let s = notice.text, !s.isEmpty {
                        Text(s).font(.system(size: 14)).foregroundStyle(.white.opacity(0.85)).lineLimit(3)
                    }
                }
                .foregroundStyle(.white)
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(14)
            .background(Theme.accent.opacity(0.28), in: RoundedRectangle(cornerRadius: 18))
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
            .shadow(color: .black.opacity(0.45), radius: 16, y: 6)
        }
        .buttonStyle(.pressable)
        .padding(.horizontal, 16)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { pulse = true }
        }
        .accessibilityIdentifier("special.notice")
    }
}

/// Video im Vollbild. Läuft es bis zum Ende, ruft es `onEnd` und schließt sich.
struct SpecialVideoView: View {
    let onEnd: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer

    init(url: URL, onEnd: @escaping () -> Void) {
        self.onEnd = onEnd
        _player = State(initialValue: AVPlayer(url: url))
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            VideoPlayer(player: player).ignoresSafeArea()
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(.white.opacity(0.18), in: Circle())
            }
            .padding(.leading, 16).padding(.top, 8)
            .accessibilityLabel("Schließen")
            .accessibilityIdentifier("special.video.close")
        }
        .onAppear { player.play() }
        .onDisappear { player.pause() }
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification)) { n in
            guard (n.object as? AVPlayerItem) === player.currentItem else { return }
            onEnd()
            dismiss()
        }
        // Keine Kennung am ganzen Fenster: Sie ging auf den Zu-Knopf über, der Test fand ihn nicht
    }
}


// MARK: - Tippen irgendwo

/// Fenster ganz oben, das nur die Ausbrüche zeichnet und keine Berührung annimmt.
private final class DurchlassFenster: UIWindow {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }
}

/// Mit `taps` sprüht jedes Tippen irgendwo in der App. Ein Tipp-Erkenner am App-Fenster hört nur mit
/// (hält nichts auf, verzögert nichts), gezeichnet wird in einem eigenen Fenster über allem, damit es
/// auch über Blättern und dem großen Player zu sehen ist.
@MainActor
final class SpecialTippen: NSObject, UIGestureRecognizerDelegate {
    static let shared = SpecialTippen()
    private var fenster: UIWindow?
    private var tap: UITapGestureRecognizer?
    private weak var ziel: UIWindow?

    func update(an: Bool) {
        guard an else {
            if let t = tap { t.view?.removeGestureRecognizer(t) }
            tap = nil; ziel = nil
            fenster?.isHidden = true; fenster = nil
            return
        }
        let szenen = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let szene = szenen.first(where: { $0.activationState == .foregroundActive }) ?? szenen.first,
              let haupt = szene.windows.first(where: { $0.isKeyWindow && !($0 is DurchlassFenster) })
                ?? szene.windows.first(where: { !($0 is DurchlassFenster) }) else { return }
        if fenster == nil {
            let w = DurchlassFenster(windowScene: szene)
            w.windowLevel = .alert + 1
            w.backgroundColor = .clear
            w.isUserInteractionEnabled = false
            let host = UIHostingController(rootView: SpecialLayer(floating: false, oben: true).ignoresSafeArea())
            host.view.backgroundColor = .clear
            w.rootViewController = host
            w.isHidden = false
            fenster = w
        }
        if ziel !== haupt {
            if let t = tap { t.view?.removeGestureRecognizer(t) }
            let g = UITapGestureRecognizer(target: self, action: #selector(getippt(_:)))
            g.cancelsTouchesInView = false
            g.delaysTouchesBegan = false
            g.delaysTouchesEnded = false
            g.delegate = self
            haupt.addGestureRecognizer(g)
            tap = g; ziel = haupt
        }
    }

    @objc private func getippt(_ g: UITapGestureRecognizer) {
        guard g.state == .ended, let w = g.view else { return }
        SpecialTheme.shared.celebrate(at: g.location(in: w))
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { true }
}

// MARK: - Vorspann

struct SpecialIntroView: View {
    let intro: SpecialIntro
    let fertig: () -> Void
    @EnvironmentObject var app: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    // Kurz warten: Beim Kaltstart liegt noch das Ladebild darüber
    @State private var start = Date().addingTimeInterval(0.6)
    @State private var stufe = 0               // 0 Feuerwerk und Fotos, 1 Kalender und Zeit
    @State private var stufeSeit = Date()
    @State private var bilder: [UIImage] = []
    @State private var stand = 0               // Foto, das in Stufe 1 verschwommen dahinter steht
    @State private var punkte: [CGPoint] = []
    @State private var vergleich: String?
    @State private var zeit = Zeit()
    @State private var gestern: Zeit?          // Kalenderblatt von gestern, wird abgerissen
    @State private var abriss: Date?
    @State private var kalRahmen: CGRect = .zero

    /// Ab hier ist das erste Foto ganz zu sehen; jedes weitere kommt `fotoTakt` Sekunden später.
    private static let bildAb = 4.6
    private static let bildVoll = 6.4
    private static let fotoTakt = 3.6
    private static let reissDauer = 1.15

    struct Zeit {
        var jahre = 0, monate = 0, tage = 0, alleTage = 0
    }

    private var farben: [Color] {
        let c = (intro.colors ?? []).compactMap { Color(hexString: $0) }
        return c.isEmpty ? [Theme.accent, .white] : c
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: false)) { tl in
            let t = tl.date.timeIntervalSince(start)
            let ts = tl.date.timeIntervalSince(stufeSeit)
            let ta = abriss.map { tl.date.timeIntervalSince($0) }
            GeometryReader { geo in
                let w = geo.size.width, h = geo.size.height
                ZStack {
                    Color.black.opacity(min(0.94, max(0, t + 0.6) * 2.5))
                    RadialGradient(colors: [farben[0].opacity(0.22), .clear], center: .bottom, startRadius: 0, endRadius: h * 0.7)
                        .opacity(min(1, max(0, t + 0.6) * 2))
                    if !reduceMotion {
                        let szene = Szene(t: t, w: w, h: h, punkte: punkte, farben: farben)
                        Canvas { ctx, _ in Self.zeichne(&ctx, szene) }
                    }
                    if !bilder.isEmpty { fotos(t: t, ts: ts, w: w, h: h) }
                    if stufe == 1 { zeitAnsicht(ts: ts, ta: ta, w: w) }
                    tippHinweis(t: t, ta: ta).position(x: w / 2, y: h - max(54, geo.safeAreaInsets.bottom + 30))
                }
                .frame(width: w, height: h)
            }
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture { tippen() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(stufe == 0 ? (intro.title ?? "") : zeitText)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { tippen() }
        .accessibilityIdentifier("special.intro")
        .onAppear {
            punkte = Self.formPunkte(intro.form ?? "circle.fill", anzahl: 200)
            vergleich = intro.compare?.randomElement()
            zeit = Self.rechne(intro.since ?? 0)
            if zeit.alleTage >= 1, let g = Calendar.current.date(byAdding: .day, value: -1, to: Date()) {
                gestern = Self.rechne(intro.since ?? 0, bis: g)
            }
            if reduceMotion { start = Date().addingTimeInterval(-Self.bildAb) }
        }
        .task { await ladeBilder() }
    }

    private var zeitText: String {
        "\(Self.teil(zeit.jahre, "Jahr", "Jahre")), \(Self.rest(zeit)), \(zeit.alleTage) Tage. \(vergleich ?? "")"
    }

    private func tippen() {
        Haptics.tap()
        let t = Date().timeIntervalSince(start)
        if stufe == 0 {
            if t < Self.bildVoll && !bilder.isEmpty {
                // Noch im Feuerwerk: gleich zum fertigen Foto springen
                withAnimation(.easeOut(duration: 0.25)) { start = Date().addingTimeInterval(-Self.bildVoll) }
                return
            }
            stand = bilder.isEmpty ? 0 : fotoIndex(t).0
            stufe = 1
            stufeSeit = Date()
            if gestern == nil { abriss = Date().addingTimeInterval(-Self.reissDauer) }
            // Erst das Blatt von gestern lesen lassen, dann reißt es von selbst ab
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if stufe == 1 { reissen() }
            }
        } else if abriss == nil {
            reissen()
        } else if let a = abriss, Date().timeIntervalSince(a) > Self.reissDauer + 0.3 {
            fertig()
        }
    }

    private func reissen() {
        guard abriss == nil else { return }
        abriss = Date()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 220_000_000)
            Haptics.tap(.medium)
            let r = kalRahmen
            if r.width > 0 { SpecialTheme.shared.celebrate(at: CGPoint(x: r.midX, y: r.midY)) }
        }
    }

    private func ladeBilder() async {
        var liste = (intro.images ?? []).filter { !$0.isEmpty }
        if liste.isEmpty, let s = intro.image, !s.isEmpty { liste = [s] }
        for s in liste.prefix(10) {
            guard let u = app.api.absoluteURL(s) else { continue }
            for versuch in 0..<2 {   // höchstens zwei Versuche je Foto
                if let r = try? await URLSession.shared.data(from: u), let i = UIImage(data: r.0) {
                    bilder.append(i)
                    break
                }
                if versuch == 0 { try? await Task.sleep(nanoseconds: 800_000_000) }
            }
        }
    }

    // MARK: Fotos

    /// Welches Foto oben liegt und wie weit es eingeblendet ist.
    private func fotoIndex(_ t: Double) -> (Int, Double) {
        let n = bilder.count
        guard n > 0 else { return (0, 0) }
        if stufe == 1 { return (min(stand, n - 1), 1) }
        var k = 0
        while k + 1 < n && t >= Self.bildVoll + Double(k + 1) * Self.fotoTakt - 0.9 { k += 1 }
        let ab = k == 0 ? Self.bildAb : Self.bildVoll + Double(k) * Self.fotoTakt - 0.9
        let dauer = k == 0 ? Self.bildVoll - Self.bildAb : 0.9
        return (k, min(1, max(0, (t - ab) / dauer)))
    }

    private func fotos(t: Double, ts: Double, w: Double, h: Double) -> some View {
        let ip = fotoIndex(t)
        let k = ip.0, p = ip.1
        let sanft = p * p * (3 - 2 * p)
        let z = stufe == 1 ? min(1, ts / 0.6) : 0
        return ZStack {
            if k > 0 && p < 1 { foto(bilder[k - 1], sanft: 1, deckung: 1 - sanft, z: z, w: w, h: h) }
            foto(bilder[k], sanft: sanft, deckung: sanft, z: z, w: w, h: h)
        }
    }

    private func foto(_ b: UIImage, sanft: Double, deckung: Double, z: Double, w: Double, h: Double) -> some View {
        let maxB = min(w - 56, 440.0), maxH = h * 0.58
        let seite = Double(b.size.width / max(1, b.size.height))
        let bw = min(maxB, maxH * seite), bh = bw / seite
        return Image(uiImage: b).resizable().scaledToFill()
            .frame(width: bw, height: bh)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(.white.opacity(0.12)))
            .shadow(color: farben[0].opacity(0.45 * sanft), radius: 30)
            .scaleEffect(0.94 + 0.06 * sanft + 0.08 * z)
            .blur(radius: 16 * z)
            .opacity(deckung * (1 - 0.72 * z))
            .position(x: w / 2, y: h * 0.47)
    }

    // MARK: Kalender und Zeit

    private func zeitAnsicht(ts: Double, ta: Double?, w: Double) -> some View {
        func ein(_ x: Double, _ ab: Double) -> Double { min(1, max(0, (x - ab) / 0.5)) }
        let a = ta ?? -10
        let zaehl = min(1, max(0, (a - 0.9) / 1.5))
        let tage = Int((Double(zeit.alleTage) * (1 - pow(1 - zaehl, 3))).rounded())
        return VStack(spacing: 6) {
            if let k = intro.title, !k.isEmpty {
                Text(k.uppercased()).font(.system(size: 13, weight: .bold)).tracking(2.5)
                    .foregroundStyle(farben[0]).opacity(ein(ts, 0.15)).offset(y: (1 - ein(ts, 0.15)) * 12)
            }
            kalender(ta: ta, w: w)
                .padding(.top, 16)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { kalRahmen = $0 }
                .opacity(ein(ts, 0.3)).scaleEffect(0.92 + 0.08 * ein(ts, 0.3))
            Text("\(tage.formatted(.number.locale(Locale(identifier: "de_DE")))) Tage")
                .font(.system(size: 40, weight: .heavy).monospacedDigit())
                .foregroundStyle(farben[0]).padding(.top, 24).opacity(ein(a, 0.9))
            if let s = intro.since_text, !s.isEmpty {
                Text(s).font(.system(size: 15)).foregroundStyle(.white.opacity(0.7)).opacity(ein(a, 1.1))
            }
            if let v = vergleich {
                Text(v).font(.system(size: 17, weight: .medium)).italic()
                    .foregroundStyle(.white.opacity(0.92)).multilineTextAlignment(.center)
                    .frame(maxWidth: min(w - 48, 360))
                    .padding(.top, 18)
                    .opacity(ein(a, 2.4)).offset(y: (1 - ein(a, 2.4)) * 12)
            }
        }
    }

    /// Abreißkalender: oben das Blatt von gestern, es wird gezupft und fällt gedreht weg, darunter steht heute.
    private func kalender(ta: Double?, w: Double) -> some View {
        let kw = min(w - 80, 290.0), kh = (kw * 0.74).rounded()
        let p = ta.map { min(1, max(0, $0 / Self.reissDauer)) } ?? 0
        let zupf = min(1, p / 0.18)
        let fall = max(0, (p - 0.18) / 0.82)
        let fe = fall * fall
        let heute = Date()
        let gesternTag = Calendar.current.date(byAdding: .day, value: -1, to: heute) ?? heute
        return ZStack(alignment: .top) {
            // Blätter darunter: die Dicke des Blocks
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(white: 0.62))
                .frame(width: kw * 0.96, height: kh).offset(y: 8)
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(white: 0.8))
                .frame(width: kw * 0.98, height: kh).offset(y: 4)
            blatt(zeit, datum: heute, kw: kw, kh: kh)
            if let g = gestern, p < 1 {
                blatt(g, datum: gesternTag, kw: kw, kh: kh)
                    .rotationEffect(.degrees(-5 * zupf - 34 * fe), anchor: .topTrailing)
                    .rotation3DEffect(.degrees(30 * fall), axis: (x: 1, y: 0, z: 0), anchor: .top, perspective: 0.5)
                    .offset(x: -50 * fe, y: 2 * zupf + 720 * fe)
                    .opacity(1 - max(0, (fall - 0.75) / 0.25))
            }
            // Bindung oben
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.3), Color(white: 0.1)], startPoint: .top, endPoint: .bottom))
                .frame(width: kw + 20, height: 20)
                .offset(y: -8)
                .shadow(color: .black.opacity(0.5), radius: 6, y: 3)
        }
        .frame(width: kw, height: kh + 8, alignment: .top)
    }

    private func blatt(_ z: Zeit, datum: Date, kw: Double, kh: Double) -> some View {
        VStack(spacing: 0) {
            Text(Self.datumText(datum)).font(.system(size: 14, weight: .bold)).tracking(1)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity).padding(.top, 20).padding(.bottom, 8)
                .background(farben[0])
            VStack(spacing: 4) {
                Text(Self.teil(z.jahre, "Jahr", "Jahre")).font(.system(size: 54, weight: .heavy))
                    .foregroundStyle(Color(white: 0.12)).lineLimit(1).minimumScaleFactor(0.6)
                Text(Self.rest(z)).font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color(white: 0.38)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: kw, height: kh)
        .background(Color(red: 0.98, green: 0.97, blue: 0.95))
        .clipShape(Blattform())
        .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
    }

    private func tippHinweis(t: Double, ta: Double?) -> some View {
        let ab = stufe == 0 ? max(0, t - Self.bildVoll - 1.2) : max(0, (ta ?? 0) - 3.5)
        let puls = 0.55 + 0.45 * sin(Date().timeIntervalSinceReferenceDate * 3)
        return Image(systemName: "hand.tap.fill").font(.system(size: 22))
            .foregroundStyle(.white.opacity(0.5 * min(1, ab) * puls))
    }

    nonisolated static func datumText(_ d: Date) -> String {
        d.formatted(.dateTime.day().month(.wide).locale(Locale(identifier: "de_DE")))
    }

    nonisolated static func teil(_ n: Int, _ eins: String, _ viele: String) -> String { "\(n) \(n == 1 ? eins : viele)" }

    nonisolated static func rest(_ z: Zeit) -> String {
        if z.monate == 0 && z.tage == 0 { return "auf den Tag genau" }
        return [z.monate > 0 ? teil(z.monate, "Monat", "Monate") : nil, z.tage > 0 ? teil(z.tage, "Tag", "Tage") : nil]
            .compactMap { $0 }.joined(separator: " und ")
    }

    nonisolated static func rechne(_ seit: Double, bis: Date = Date()) -> Zeit {
        let cal = Calendar.current
        let a = Date(timeIntervalSince1970: seit)
        let c = cal.dateComponents([.year, .month, .day], from: cal.startOfDay(for: a), to: cal.startOfDay(for: bis))
        let alle = cal.dateComponents([.day], from: cal.startOfDay(for: a), to: cal.startOfDay(for: bis)).day ?? 0
        return Zeit(jahre: max(0, c.year ?? 0), monate: max(0, c.month ?? 0), tage: max(0, c.day ?? 0), alleTage: max(0, alle))
    }

    // MARK: Form aus einem Symbol

    /// Umriss des Symbols als Punkte (-0.5…0.5), dem Winkel nach geordnet und gleichmäßig ausgedünnt.
    static func formPunkte(_ symbol: String, anzahl: Int = 160) -> [CGPoint] {
        let px = 160
        let conf = UIImage.SymbolConfiguration(pointSize: 120, weight: .bold)
        guard let sym = UIImage(systemName: symbol, withConfiguration: conf)?
            .withTintColor(.black, renderingMode: .alwaysOriginal) else { return kreis(anzahl) }
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = false
        let sw = Double(sym.size.width), sh = Double(sym.size.height)
        guard sw > 0, sh > 0 else { return kreis(anzahl) }
        let k = min(Double(px - 10) / sw, Double(px - 10) / sh)
        let rect = CGRect(x: (Double(px) - sw * k) / 2, y: (Double(px) - sh * k) / 2, width: sw * k, height: sh * k)
        let img = UIGraphicsImageRenderer(size: CGSize(width: px, height: px), format: fmt).image { _ in sym.draw(in: rect) }
        guard let cg = img.cgImage else { return kreis(anzahl) }
        var buf = [UInt8](repeating: 0, count: px * px * 4)
        buf.withUnsafeMutableBytes { p in
            if let c = CGContext(data: p.baseAddress, width: px, height: px, bitsPerComponent: 8, bytesPerRow: px * 4,
                                 space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                c.draw(cg, in: CGRect(x: 0, y: 0, width: px, height: px))
            }
        }
        func voll(_ x: Int, _ y: Int) -> Bool { x >= 0 && y >= 0 && x < px && y < px && buf[(y * px + x) * 4 + 3] > 127 }
        var rand: [(Double, Double)] = []
        var sx = 0.0, sy = 0.0, n = 0.0
        for y in 0..<px { for x in 0..<px where voll(x, y) {
            sx += Double(x); sy += Double(y); n += 1
            if !voll(x - 1, y) || !voll(x + 1, y) || !voll(x, y - 1) || !voll(x, y + 1) { rand.append((Double(x), Double(y))) }
        } }
        guard n > 50, rand.count >= anzahl / 2 else { return kreis(anzahl) }
        let cx = sx / n, cy = sy / n
        rand.sort { atan2($0.1 - cy, $0.0 - cx) < atan2($1.1 - cy, $1.0 - cx) }
        let schritt = Double(rand.count) / Double(anzahl)
        return (0..<anzahl).map { i in
            let r = rand[min(rand.count - 1, Int(Double(i) * schritt))]
            return CGPoint(x: (r.0 - Double(px) / 2) / Double(px), y: (r.1 - Double(px) / 2) / Double(px))
        }
    }

    private static func kreis(_ n: Int) -> [CGPoint] {
        (0..<n).map { i in
            let a = Double(i) / Double(n) * 2 * Double.pi
            return CGPoint(x: cos(a) * 0.45, y: sin(a) * 0.45)
        }
    }

    // MARK: Feuerwerk

    struct Szene {
        let t: Double, w: Double, h: Double
        let punkte: [CGPoint]
        let farben: [Color]
    }

    /// Start, Flugzeit, Startpunkt x, Platzpunkt x/y (Anteile von Breite und Höhe), Farbe; `zu`: fliegt zur Mitte
    /// und platzt dort mit den anderen zusammen als die Form
    private struct Rakete { let los, flug, x0, ax, ay: Double; let f: Int; let zu: Bool }
    nonisolated private static let raketen: [Rakete] = [
        Rakete(los: 0.10, flug: 1.00, x0: 0.22, ax: 0.24, ay: 0.26, f: 1, zu: false),
        Rakete(los: 0.45, flug: 1.00, x0: 0.80, ax: 0.77, ay: 0.21, f: 2, zu: false),
        Rakete(los: 1.20, flug: 1.30, x0: 0.16, ax: 0.50, ay: 0.40, f: 0, zu: true),
        Rakete(los: 1.20, flug: 1.30, x0: 0.50, ax: 0.50, ay: 0.40, f: 0, zu: true),
        Rakete(los: 1.20, flug: 1.30, x0: 0.84, ax: 0.50, ay: 0.40, f: 0, zu: true),
    ]
    /// Die Form platzt bei `formT` aus der Mitte, ist nach `auf` offen, hängt `halten` und regnet in `regen` herunter
    nonisolated private static let formT = 2.5, formX = 0.5, formY = 0.40, formGroesse = 0.82
    nonisolated private static let auf = 0.9, halten = 1.0, regen = 2.0

    nonisolated private static func rnd(_ i: Int, _ k: Int) -> Double {
        var x = UInt64(truncatingIfNeeded: i &* 73_856_093 ^ k &* 19_349_663) &+ 0x9E37_79B9_7F4A_7C15
        x = (x ^ (x >> 30)) &* 0xBF58_476D_1CE4_E5B9
        x = (x ^ (x >> 27)) &* 0x94D0_49BB_1331_11EB
        x ^= x >> 31
        return Double(x % 10_000) / 10_000
    }

    nonisolated private static func punkt(_ ctx: inout GraphicsContext, _ x: Double, _ y: Double, _ r: Double, _ c: Color, _ a: Double) {
        guard a > 0.01 else { return }
        ctx.fill(Path(ellipseIn: CGRect(x: x - r * 3, y: y - r * 3, width: r * 6, height: r * 6)), with: .color(c.opacity(a * 0.22)))
        ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(c.opacity(a)))
    }

    nonisolated private static func blitz(_ ctx: inout GraphicsContext, _ x: Double, _ y: Double, _ r: Double, _ a: Double, _ c: Color) {
        guard a > 0.01 else { return }
        let g = Gradient(stops: [.init(color: .white.opacity(a), location: 0), .init(color: c.opacity(a * 0.5), location: 0.35),
                                 .init(color: c.opacity(0), location: 1)])
        ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                 with: .radialGradient(g, center: CGPoint(x: x, y: y), startRadius: 0, endRadius: r))
    }

    /// Zwei Raketen platzen rund, ihre Funken regnen herunter. Dann fliegen drei zusammen zur Mitte und platzen dort
    /// gemeinsam: Die Funken schießen in der Form auseinander, sie hängt kurz und regnet dann Funke für Funke herunter
    /// (jeder fällt anders schnell, glimmt anders lang und zieht einen Schweif).
    nonisolated private static func zeichne(_ ctx: inout GraphicsContext, _ s: Szene) {
        guard s.t > 0, s.t < formT + auf + halten + regen + 0.8, !s.punkte.isEmpty else { return }
        ctx.blendMode = .plusLighter
        let basis = min(s.w, s.h * 0.62)
        let nf = s.farben.count
        for (i, r) in raketen.enumerated() {
            let ax = r.ax * s.w, ay = r.ay * s.h
            let x0 = r.x0 * s.w, y0 = s.h + 10
            let farbe = s.farben[r.f % nf]
            // Aufstieg: wird oben langsamer, zieht eine Spur
            let p = (s.t - r.los) / r.flug
            if p > 0 && p < 1 {
                func lage(_ q: Double) -> (Double, Double) {
                    (x0 + (ax - x0) * (1 - pow(1 - q, 1.6)) + sin(q * 9 + Double(i)) * 3, y0 + (ay - y0) * (1 - pow(1 - q, 2.2)))
                }
                for k in stride(from: 14, through: 1, by: -1) {
                    let q = p - Double(k) * 0.016
                    guard q > 0 else { continue }
                    let (x, y) = lage(q)
                    punkt(&ctx, x + (rnd(i * 31 + k, 2) - 0.5) * 3, y, 1.6 * (1 - Double(k) / 16), farbe, (1 - Double(k) / 15) * 0.6)
                }
                let (x, y) = lage(p)
                punkt(&ctx, x, y, 2.8, .white, 1)
                punkt(&ctx, x, y, 3.5, farbe, 0.6)
            }
            guard !r.zu else { continue }
            // Runde Kugel: schnell auseinander, wird langsamer, dann regnen die Funken mit Schweif herunter
            let te = s.t - r.los - r.flug
            guard te >= 0, te <= 2.4 else { continue }
            if te < 0.3 { blitz(&ctx, ax, ay, 30 + te * 160, (1 - te / 0.3) * 0.5, farbe) }
            let gross = 0.15 * basis, n = 70
            let a = max(0, 1 - te / 2.4)
            for j in 0..<n {
                let wi = Double(j) / Double(n) * 2 * Double.pi + (rnd(j, i) - 0.5) * 0.3
                let v = (0.7 + 0.3 * rnd(j, i + 3)) * gross
                let aj = a * (te > 0.8 ? 0.6 + 0.4 * sin(s.t * 19 + Double(j)) : 1)
                for k in stride(from: 2, through: 0, by: -1) {
                    let tt = te - Double(k) * 0.06
                    guard tt >= 0 else { continue }
                    let e = 1 - pow(1 - min(1, tt / 0.8), 3)
                    let x = ax + cos(wi) * v * e, y = ay + sin(wi) * v * e + 30 * tt * tt
                    let c = k == 0 && rnd(j, 9) < 0.25 ? Color.white : farbe
                    punkt(&ctx, x, y, k > 0 ? 1.2 : 1.9, c, aj * (k > 0 ? 0.35 : 1))
                }
            }
        }
        // Die gemeinsame Form
        let te = s.t - formT
        guard te >= 0 else { return }
        let cx = formX * s.w, cy = formY * s.h, gross = formGroesse * basis
        if te < 0.5 { blitz(&ctx, cx, cy, 60 + te * 320, (1 - te / 0.5) * 0.7, s.farben[0]) }
        for (j, f) in s.punkte.enumerated() {
            let verz = rnd(j, 13) * 0.35
            let tr = te - auf - halten - verz
            let dauer = regen * (0.55 + 0.45 * rnd(j, 19))
            let blass = tr > 0 ? max(0, 1 - tr / dauer) : 1
            guard blass > 0 else { continue }
            let fall = 40 + 80 * rnd(j, 17), drift = (rnd(j, 7) - 0.5) * 22
            let fj = s.farben[j % nf]
            let a = blass * (te > auf ? 0.68 + 0.32 * sin(s.t * 17 + Double(j) * 1.7) : 1)
            let spur = tr > 0 ? 5 : (te < auf ? 2 : 0)
            let dt = tr > 0 ? 0.035 : 0.05
            for k in stride(from: spur, through: 0, by: -1) {
                let tt = te - Double(k) * dt
                guard tt >= 0 else { continue }
                let e = 1 - pow(1 - min(1, tt / auf), 3)
                var x = cx + f.x * gross * e, y = cy + f.y * gross * e + 6 * tt * tt
                let r2 = tt - auf - halten - verz
                if r2 > 0 { y += fall * r2 * r2 + 8 * r2; x += drift * r2 }
                let c = k == 0 && rnd(j, 11) < 0.18 ? Color.white : fj
                let ak = k > 0 ? 0.22 * (1 - Double(k) / Double(spur + 1)) : 1
                punkt(&ctx, x, y, k > 0 ? 1.1 : (tr > 0 ? 2.0 : 2.4), c, a * ak)
            }
        }
    }
}

/// Kalenderblatt: oben gezackt (abgerissen), unten runde Ecken.
private struct Blattform: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let zahn = 5.0, n = max(8, Int(r.width / 9))
        let breite = r.width / Double(n)
        p.move(to: CGPoint(x: r.minX, y: r.minY + zahn))
        for i in 1...n {
            let x = r.minX + breite * Double(i)
            p.addLine(to: CGPoint(x: x - breite / 2, y: r.minY))
            p.addLine(to: CGPoint(x: x, y: r.minY + zahn))
        }
        let rr = 12.0
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - rr))
        p.addQuadCurve(to: CGPoint(x: r.maxX - rr, y: r.maxY), control: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX + rr, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.maxY - rr), control: CGPoint(x: r.minX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

/// Brief nach dem Video: Zeile für Zeile (längere bleiben länger allein), die letzte ist der Gruß.
/// Tippen zeigt sofort alles, nochmal Tippen schließt.
struct SpecialBriefView: View {
    let zeilen: [String]
    let farbe: Color
    let fertig: () -> Void
    @State private var sichtbar = 0
    @State private var allesDa = false
    @State private var lauf: Task<Void, Never>?

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                Color.black.opacity(0.98).ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 16) {
                        ForEach(Array(zeilen.enumerated()), id: \.offset) { i, z in
                            let gruss = i == zeilen.count - 1
                            Text(z)
                                .font(.system(size: gruss ? 21 : 20, weight: gruss ? .bold : .medium))
                                .italic(gruss)
                                .foregroundStyle(gruss ? farbe : .white)
                                .multilineTextAlignment(.center)
                                .padding(.top, gruss ? 8 : 0)
                                .opacity(i < sichtbar ? 1 : 0)
                                .offset(y: i < sichtbar ? 0 : 10)
                        }
                    }
                    .frame(maxWidth: 520)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 70)
                    .frame(maxWidth: .infinity, minHeight: geo.size.height)
                }
                .scrollIndicators(.hidden)
                Image(systemName: "hand.tap.fill").font(.system(size: 22))
                    .foregroundStyle(.white.opacity(allesDa ? 0.45 : 0))
                    .padding(.bottom, max(30, geo.safeAreaInsets.bottom + 10))
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { tippen() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(zeilen.prefix(sichtbar).joined(separator: "\n"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { tippen() }
        .accessibilityIdentifier("special.brief")
        .onAppear { starten() }
        .onDisappear { lauf?.cancel() }
    }

    private func starten() {
        lauf?.cancel()
        lauf = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 700_000_000)
            for z in zeilen {     // so viele Runden wie Zeilen, dann Schluss
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 1.1)) { sichtbar += 1 }
                try? await Task.sleep(nanoseconds: UInt64((1.4 + Double(z.count) * 0.045) * 1_000_000_000))
            }
            withAnimation(.easeIn(duration: 0.6)) { allesDa = true }
        }
    }

    private func tippen() {
        Haptics.tap()
        if sichtbar < zeilen.count {
            lauf?.cancel()
            withAnimation(.easeOut(duration: 0.4)) { sichtbar = zeilen.count; allesDa = true }
        } else {
            fertig()
        }
    }
}
