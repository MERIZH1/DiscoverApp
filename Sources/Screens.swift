import SwiftUI
import Combine
import UIKit
import ImageIO
import AVKit
import CoreSpotlight
import UniformTypeIdentifiers

/// Playlists in der iOS-Suche (Spotlight) indexieren.
func indexPlaylistsInSpotlight(_ pls: [Playlist]) {
    let items = pls.prefix(150).map { pl -> CSSearchableItem in
        let attr = CSSearchableItemAttributeSet(contentType: .content)
        attr.title = pl.name
        attr.contentDescription = "Discover-Playlist"
        return CSSearchableItem(uniqueIdentifier: pl.uri, domainIdentifier: "discover.playlist", attributeSet: attr)
    }
    CSSearchableIndex.default().indexSearchableItems(items)
}

/// AirPlay-Routen-Button (HomePod, AppleTV, AirPlay-Boxen).
struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = UIColor(white: 1, alpha: 0.85)
        v.activeTintColor = UIColor(red: 0.12, green: 0.84, blue: 0.38, alpha: 1)
        v.prioritizesVideoDevices = false
        return v
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

// Wisch-zurueck-Geste IMMER erlauben — auch bei eigenem/verstecktem Back-Button.
extension UINavigationController: UIGestureRecognizerDelegate {
    open override func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.delegate = self
    }
    public func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        viewControllers.count > 1
    }
}

// MARK: - Haptik
enum Haptics {
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let medium = UIImpactFeedbackGenerator(style: .medium)
    @MainActor static func tap(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        let g = style == .medium ? medium : light
        g.impactOccurred()
        g.prepare()
    }
}

// MARK: - Appearance
func configureAppearance(glass: Bool = false) {
    let nav = UINavigationBarAppearance()
    if glass {
        nav.configureWithTransparentBackground()
        nav.backgroundColor = .clear
    } else {
        nav.configureWithOpaqueBackground()
        nav.backgroundColor = .black
    }
    nav.shadowColor = .clear
    nav.titleTextAttributes = [.foregroundColor: UIColor.white]
    nav.largeTitleTextAttributes = [.foregroundColor: UIColor.white]
    // Zurueck-Button: nur Pfeil, kein Text (wie PWA)
    let back = UIBarButtonItemAppearance(style: .plain)
    back.normal.titleTextAttributes = [.foregroundColor: UIColor.clear]
    back.highlighted.titleTextAttributes = [.foregroundColor: UIColor.clear]
    back.focused.titleTextAttributes = [.foregroundColor: UIColor.clear]
    back.disabled.titleTextAttributes = [.foregroundColor: UIColor.clear]
    nav.backButtonAppearance = back
    UINavigationBar.appearance().tintColor = .white
    UINavigationBar.appearance().standardAppearance = nav
    UINavigationBar.appearance().scrollEdgeAppearance = nav
    UINavigationBar.appearance().compactAppearance = nav
    // Tab-Bar: bei Liquid Glass NICHT anfassen -> iOS 26 rendert die native
    // Liquid-Glass-Tab-Bar (durchscheinend). Nur ohne Glas opakes Schwarz erzwingen.
    if !glass {
        let tab = UITabBarAppearance()
        tab.configureWithOpaqueBackground()
        tab.backgroundColor = .black; tab.shadowColor = .clear
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab
    }
}

struct GlassSymbolButton: View {
    @Environment(\.liquidGlass) private var glass
    let systemName: String
    var active = false
    var size: CGFloat = 44
    var symbolSize: CGFloat = 18
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: symbolSize, weight: .semibold))
                .foregroundStyle(active ? Theme.accent : Theme.text)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: size, height: size)
                .overlay(alignment: .bottom) {
                    // Wie bei Spotify: Der Punkt zeigt auch auf hellem Cover, dass der Modus an ist
                    if active {
                        Circle().fill(Theme.accent).frame(width: 5, height: 5).padding(.bottom, 5)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .animation(Motion.quick, value: systemName)
                .animation(Motion.spring, value: active)
                .glassButton(glass, shape: Circle(), fallback: Theme.input.opacity(0.92),
                             tint: active ? Theme.accent.opacity(0.22) : nil)
                .contentShape(Circle())
        }
        .buttonStyle(.pressable)
    }
}

/// Durchschnittsfarbe eines Covers (fuer den Playlist-Hero-Verlauf wie in der PWA).
func averageColor(_ urlStr: String?) async -> Color? {
    guard let s = urlStr, let u = URL(string: s),
          let (d, _) = try? await URLSession.shared.data(from: u),
          let cg = UIImage(data: d)?.cgImage else { return nil }
    var px = [UInt8](repeating: 0, count: 4)
    let cs = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8,
                              bytesPerRow: 4, space: cs,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    ctx.interpolationQuality = .low
    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    return Color(red: Double(px[0]) / 255, green: Double(px[1]) / 255, blue: Double(px[2]) / 255)
}

// MARK: - Navigation pro Tab
/// Ziel von „Gehe zu Künstler/Album“.
struct TrackTarget: Hashable {
    let track: Track
    let artist: Bool
}

/// Jeder Tab hat seinen eigenen Stapel. „Gehe zu“ öffnet die Seite im aktuellen Tab,
/// die Tab-Leiste bleibt sichtbar, Zurück führt zur vorigen Seite. Aus dem großen
/// Player heraus schließt der sich zuerst.
@MainActor final class TabRouter: ObservableObject {
    enum Tab: Hashable { case home, search, library, radio }
    @Published var tab: Tab = .home
    @Published var home = NavigationPath()
    @Published var search = NavigationPath()
    @Published var library = NavigationPath()
    @Published var radio = NavigationPath()
    @Published var playerOpen = false

    func open(_ target: TrackTarget) {
        if playerOpen {
            playerOpen = false
            // Erst nach dem Schließen schieben, sonst verschluckt SwiftUI den Schritt
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in self?.push(target) }
        } else {
            push(target)
        }
    }
    private func push(_ target: TrackTarget) {
        switch tab {
        case .home: home.append(target)
        case .search: search.append(target)
        case .library: library.append(target)
        case .radio: radio.append(target)
        }
    }
}

// MARK: - Mitwachsendes Cover (AUFTRAG Phase 2)
// Das angetippte Cover zoomt in die neue Seite bzw. den Player und beim Zurückgehen wieder hinein.
// Der Namespace kommt aus der Umgebung des jeweiligen NavigationStack. „Bewegung reduzieren“
// behandelt iOS bei Zoom-Übergängen selbst (dann Überblenden).
private struct ZoomNSKey: EnvironmentKey { static let defaultValue: Namespace.ID? = nil }
extension EnvironmentValues {
    var zoomNS: Namespace.ID? {
        get { self[ZoomNSKey.self] }
        set { self[ZoomNSKey.self] = newValue }
    }
}
private struct ZoomQuelle: ViewModifier {
    @Environment(\.zoomNS) private var ns
    let id: String
    func body(content: Content) -> some View {
        if let ns { content.matchedTransitionSource(id: id, in: ns) } else { content }
    }
}
private struct ZoomZiel: ViewModifier {
    @Environment(\.zoomNS) private var ns
    let id: String
    func body(content: Content) -> some View {
        if let ns { content.navigationTransition(.zoom(sourceID: id, in: ns)) } else { content }
    }
}
extension View {
    func zoomQuelle(_ id: String) -> some View { modifier(ZoomQuelle(id: id)) }
    func zoomZiel(_ id: String) -> some View { modifier(ZoomZiel(id: id)) }
}

private struct TabRouterKey: EnvironmentKey { static let defaultValue: TabRouter? = nil }
extension EnvironmentValues {
    /// Fehlt außerhalb der Tabs (z. B. in Vorschauen). Dann gehen die Ziele wie früher als Blatt auf.
    var tabRouter: TabRouter? {
        get { self[TabRouterKey.self] }
        set { self[TabRouterKey.self] = newValue }
    }
}
extension View {
    func trackTargetDestination() -> some View {
        navigationDestination(for: TrackTarget.self) { t in
            TrackTargetView(track: t.track, kind: t.artist ? .artist : .album)
        }
    }
}

// MARK: - Main
struct MainView: View {
    @Environment(\.playerRef) private var playerRef
    private var player: PlayerController { playerRef! }
    @EnvironmentObject var now: NowPlayingState
    @EnvironmentObject var sync: SyncManager
    @EnvironmentObject var app: AppState
    @StateObject private var router = TabRouter()
    @State private var keyboardVisible = false
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var special = SpecialTheme.shared
    @State private var resumeAfterVideo = false
    @State private var nachVideo: SpecialIntro?     // Vorspann mit Video: danach Brief und Playlist
    @State private var briefFuer: SpecialIntro?     // Brief nach dem Video, danach die Playlist
    @Namespace private var playerZoom

    var body: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $router.tab) {
                HomeView().tabItem { Label("Home", systemImage: "house.fill") }.tag(TabRouter.Tab.home)
                SearchView().tabItem { Label("Suchen", systemImage: "magnifyingglass") }.tag(TabRouter.Tab.search)
                LibraryView().tabItem { Label("Bibliothek", systemImage: "books.vertical.fill") }.tag(TabRouter.Tab.library)
                RadioView().tabItem { Label("Radio", systemImage: "antenna.radiowaves.left.and.right") }.tag(TabRouter.Tab.radio)
            }
            .tint(Theme.text)
            VStack(spacing: 8) {
                // EIN Player — zeigt lokal ODER das Remote-Geraet (kein doppelter Banner mehr)
                if (now.hasContent || sync.remote?.track != nil) && !keyboardVisible {
                    NowPlayingBar(showPlayer: $router.playerOpen)
                        .environment(\.zoomNS, playerZoom)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(Motion.spring, value: now.hasContent)
            .padding(.horizontal, app.liquidGlass ? 14 : 8)
            .padding(.bottom, app.liquidGlass ? 58 : 50)
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .animation(.easeInOut(duration: 0.18), value: keyboardVisible)
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { updateKeyboard($0) }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidChangeFrameNotification)) { updateKeyboard($0) }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardVisible = false }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { _ in keyboardVisible = false }
        }
        .overlay { SpecialLayer(rain: true).ignoresSafeArea() }
        // Sonderdesign: Einblendung ab Uhrzeit, Nachricht
        .overlay(alignment: .top) {
            if special.noticeDue, let n = special.notice, !special.videoOpen {
                SpecialNoticeBanner(notice: n) { special.openVideo() }
                    .padding(.top, 6)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(Motion.spring, value: special.noticeDue && special.notice != nil)
        .overlay {
            // Bringt der Vorspann einen Brief mit, ersetzt der die Nachricht
            if let m = special.message, !special.introOffen, special.intro?.brief?.isEmpty ?? true {
                SpecialMessageView(message: m, close: { special.closeMessage() }, play: {
                    special.closeMessage()
                    guard let uri = m.uri else { return }
                    Task {
                        if let r = try? await app.api.playlistTracks(uri), !r.tracks.isEmpty {
                            player.play(tracks: r.tracks, startAt: 0, contextName: r.name ?? "", contextURI: uri)
                        }
                    }
                })
                .onAppear { special.messageAppeared() }
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.3), value: special.message)
        // Vorspann beim Öffnen (Sonderdesign): über allem, letztes Tippen öffnet die Playlist
        .overlay {
            if special.introOffen, let i = special.intro {
                SpecialIntroView(intro: i) { introFertig(i) }
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.5), value: special.introOffen)
        .overlay {
            if let i = briefFuer, let b = i.brief, !b.isEmpty {
                SpecialBriefView(zeilen: b, farbe: Theme.accent) {
                    briefFuer = nil
                    playlistNachIntro(i)
                }
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.6), value: briefFuer != nil)
        .fullScreenCover(isPresented: $special.videoOpen, onDismiss: {
            special.videoClosed()
            if resumeAfterVideo { player.resume(); resumeAfterVideo = false }
            if let i = nachVideo { nachVideo = nil; weiterNachVideo(i) }
        }) {
            if let p = special.videoPath, let u = app.api.absoluteURL(p) {
                SpecialVideoView(url: u) { special.videoFinished() }
            } else {
                Color.black.ignoresSafeArea()
            }
        }
        .onChange(of: special.videoOpen) { _, open in
            if open && player.isPlaying { resumeAfterVideo = true; player.pause() }
        }
        .overlay(alignment: .top) {
            if !sync.injectToast.isEmpty {
                Text(sync.injectToast)
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(.black)
                    .padding(.horizontal, 18).padding(.vertical, 10)
                    .background(Theme.accent).clipShape(Capsule())
                    .shadow(color: .black.opacity(0.4), radius: 8, y: 3)
                    .padding(.top, 6)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(Motion.spring, value: sync.injectToast)
        .overlay(alignment: .bottom) {
            if !app.toast.isEmpty {
                Text(app.toast)
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(.black)
                    .padding(.horizontal, 18).padding(.vertical, 10)
                    .background(Theme.accent).clipShape(Capsule())
                    .shadow(color: .black.opacity(0.4), radius: 8, y: 3)
                    .padding(.bottom, 96)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(Motion.spring, value: app.toast)
        .onAppear { configureAppearance(glass: app.liquidGlass) }
        .task { SpecialTheme.shared.start(api: app.api) }
        .onChange(of: router.playerOpen) { _, open in
            if open { dismissKeyboard(); keyboardVisible = false }
        }
        .onChange(of: scenePhase) { _, phase in
            // Sperren/Entsperren feuert Keyboard-Notifications mit unsinnigen Frames
            // (mid-animation / off-screen) -> keyboardVisible haengt und der Mini-Player
            // landet "in der Luft". Beim Hintergrund Keyboard schliessen, und in JEDEM
            // Phasenwechsel den Keyboard-Status sauber zuruecksetzen.
            if phase == .background {
                dismissKeyboard()
                // Nur ZWISCHENSTAND: die App spielt im Hintergrund weiter, der
                // Song ist nicht vorbei. Eine echte Meldung wuerde die Meldung
                // am Songende blockieren.
                app.player.flushPlayStats(completed: false, partial: true)
            }
            if phase == .active {
                app.refreshPlaylistsIfStale()
                Task { await SpecialTheme.shared.refresh(app.api) }
            }
            keyboardVisible = false
        }
        .sheet(isPresented: $router.playerOpen) {
            PlayerView().environmentObject(router).environment(\.tabRouter, router)
                .navigationTransition(.zoom(sourceID: "player", in: playerZoom))
        }
        .environmentObject(router)
        .environment(\.tabRouter, router)
    }

    /// Vorspann zu Ende: Playlist auf der Startseite öffnen, mit `autoplay` ab Song 1 spielen (nur wenn gerade nichts läuft).
    private func introFertig(_ i: SpecialIntro) {
        special.introSchliessen()
        if let v = i.video, !v.isEmpty {
            nachVideo = i
            special.openIntroVideo(v)
            return
        }
        weiterNachVideo(i)
    }

    /// Nach dem Video (oder ohne Video): erst der Brief, wenn es einen gibt, dann die Playlist.
    private func weiterNachVideo(_ i: SpecialIntro) {
        if let b = i.brief, !b.isEmpty { briefFuer = i; return }
        playlistNachIntro(i)
    }

    private func playlistNachIntro(_ i: SpecialIntro) {
        guard let uri = i.uri, !uri.isEmpty else { return }
        let karte = special.card
        router.playerOpen = false
        router.tab = .home
        router.home.append(HomeItem(uri: uri, name: karte?.title ?? "", image: karte?.image ?? i.image, sub: karte?.sub, type: "playlist"))
        guard i.autoplay == true, !player.isPlaying else { return }
        Task {
            if let r = try? await app.api.playlistTracks(uri), !r.tracks.isEmpty {
                player.play(tracks: r.tracks, startAt: 0, contextName: karte?.title ?? r.name ?? "", contextURI: uri)
            }
        }
    }

    private func updateKeyboard(_ note: Notification) {
        guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let screen = UIScreen.main.bounds
        let overlap = max(0, screen.maxY - frame.minY)
        keyboardVisible = overlap > 80 && frame.minY < screen.maxY
    }

    private func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

// MARK: - Pills
struct Pill: View {
    let text: String
    let active: Bool
    var activeBg: Color = .white
    var icon: String? = nil
    let tap: () -> Void
    @Environment(\.liquidGlass) private var glass
    var body: some View {
        Button(action: tap) {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon).font(.system(size: 12, weight: .semibold)) }
                Text(text).font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(active ? .black : Theme.text)
            .padding(.horizontal, 14).padding(.vertical, 7)
            .glassSurface(active ? false : glass, shape: Capsule(), fallback: active ? activeBg : Theme.input)
            .clipShape(Capsule())
            .animation(Motion.quick, value: active)
        }.buttonStyle(.pressable)
    }
}

// MARK: - Lade-Anzeige (Spinner + "Lädt" mit animierten Punkten, wie PWA)
/// Antippen sichtbar machen: Zeile und Karte geben unter dem Finger leicht nach.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.spring(duration: 0.28, bounce: 0.4), value: configuration.isPressed)
    }
}
extension ButtonStyle where Self == PressableStyle {
    static var pressable: PressableStyle { PressableStyle() }
}

/// Platzhalter-Zeilen statt Lade-Kreisel: Die Seite steht sofort und fuellt sich dann.
struct SkeletonRows: View {
    var rows = 9
    @State private var dim = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        VStack(spacing: 14) {
            ForEach(0..<rows, id: \.self) { i in
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 4).fill(Theme.card).frame(width: 50, height: 50)
                    VStack(alignment: .leading, spacing: 8) {
                        RoundedRectangle(cornerRadius: 3).fill(Theme.card)
                            .frame(width: CGFloat(150 + (i * 47) % 90), height: 12)
                        RoundedRectangle(cornerRadius: 3).fill(Theme.card)
                            .frame(width: CGFloat(90 + (i * 31) % 60), height: 10)
                    }
                    Spacer()
                }
            }
        }
        .padding(.horizontal).padding(.top, 12)
        .frame(maxHeight: .infinity, alignment: .top)
        .opacity(dim ? 0.45 : 1)
        .allowsHitTesting(false)
        .accessibilityLabel("Lädt")
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { dim = true }
        }
    }
}

/// Statt einer leeren Seite: sagen, was los ist, und einen neuen Versuch anbieten.
struct LoadFailedView: View {
    var text = "Konnte nicht geladen werden"
    let retry: () -> Void
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "wifi.exclamationmark").font(.system(size: 26)).foregroundStyle(Theme.mute)
            Text(text).font(.system(size: 14)).foregroundStyle(Theme.sub)
            Button("Erneut versuchen", action: retry)
                .font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.accent)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 40)
    }
}

struct LoadingView: View {
    var text = "Lädt"
    @State private var dots = 0
    private let timer = Timer.publish(every: 0.35, on: .main, in: .common).autoconnect()
    var body: some View {
        VStack(spacing: 10) {
            ProgressView().tint(Theme.accent).scaleEffect(1.3)
            HStack(spacing: 0) {
                Text(text)
                Text(String(repeating: ".", count: dots)).frame(width: 16, alignment: .leading)
            }
            .font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.sub)
            .frame(height: 16)
        }
        .frame(maxWidth: .infinity)
        .onReceive(timer) { _ in dots = (dots + 1) % 4 }
    }
}

// MARK: - Track-Kontextmenue (Long-Press + "…")
struct TrackMenu: View, Equatable {
    let track: Track
    var onShowArtist: (() -> Void)? = nil
    var onShowAlbum: (() -> Void)? = nil
    var onAddToPlaylist: (() -> Void)? = nil
    var onSendToUser: (() -> Void)? = nil
    var onFixYTMatch: (() -> Void)? = nil
    var onRemoveFromPlaylist: (() -> Void)? = nil
    static func == (lhs: TrackMenu, rhs: TrackMenu) -> Bool {
        lhs.track.uri == rhs.track.uri &&
        lhs.track.name == rhs.track.name &&
        lhs.track.artist == rhs.track.artist &&
        lhs.track.downloaded == rhs.track.downloaded &&
        (lhs.onShowArtist != nil) == (rhs.onShowArtist != nil) &&
        (lhs.onShowAlbum != nil) == (rhs.onShowAlbum != nil) &&
        (lhs.onAddToPlaylist != nil) == (rhs.onAddToPlaylist != nil) &&
        (lhs.onSendToUser != nil) == (rhs.onSendToUser != nil) &&
        (lhs.onFixYTMatch != nil) == (rhs.onFixYTMatch != nil) &&
        (lhs.onRemoveFromPlaylist != nil) == (rhs.onRemoveFromPlaylist != nil)
    }
    // WICHTIG: NICHT beobachten (kein @EnvironmentObject), sonst zeichnet das
    // offene Menue bei jedem Player-Tick neu (Flackern). Referenz nur lesen.
    private var app: AppState? { DiscoverServices.app }

    private var others: [Profile] {
        (app?.allProfiles ?? []).filter { $0.id != app?.profile?.id }
    }
    private var onSpotify: Bool { track.uri.hasPrefix("spotify:track:") }
    private var hasAlbum: Bool { !(track.album ?? "").isEmpty || !(track.album_uri ?? "").isEmpty }
    private func sendTo(_ p: Profile) {
        guard let api = app?.api else { return }
        Haptics.tap()
        Task { _ = await api.pushToProfile(p.id, track: track); app?.flash("Gesendet an \(p.name) ✓") }
    }
    private func falscheFassung() {
        guard let app else { return }
        Haptics.tap()
        Task {
            let r = await app.player.falscheFassung(track)
            app.flash(r.meldung)
            if r.keinAnderer { onFixYTMatch?() }
        }
    }
    private func autoFixYTMatch() {
        guard let app else { return }
        Haptics.tap()
        Task {
            let r = await app.api.ytAutoFix(track)
            if r.ok {
                if app.player.current?.uri == track.uri { app.player.reloadCurrent() }
                app.flash("Match geändert ✓")
            } else {
                app.flash(r.fehler ?? "Automatischer Fix fehlgeschlagen")
                if r.keinAnderer { onFixYTMatch?() }     // kein anderer Treffer: gleich von Hand wählen
            }
        }
    }

    // Reihenfolge wie im Web (Wiki `interface`, „Menüs“): Einreihen · Gehe zu · Mehr · Löschendes (rot) zuletzt.
    var body: some View {
        // Schnellaktionen als Symbolreihe oben (ControlGroup zeigt sie gleich gross nebeneinander)
        ControlGroup {
            Button { app?.player.playNext(track); Haptics.tap() } label: { Label("Als Nächstes", systemImage: "text.line.first.and.arrowtriangle.forward") }
            Button { app?.player.addToQueue(track); Haptics.tap() } label: { Label("Warteschlange", systemImage: "text.badge.plus") }
            Menu {
                if track.isLocal {
                    Button { copyArtistName() } label: { Label("Künstler und Titel kopieren", systemImage: "doc.on.doc") }
                } else {
                    if onSpotify {
                        Button { copySpotify() } label: { Label("Spotify-Link kopieren", systemImage: "link") }
                    }
                    Button { Task { await copyYouTube() } } label: { Label("YouTube-Link kopieren", systemImage: "play.rectangle") }
                }
                if !others.isEmpty {
                    Section("An Profil senden") {
                        ForEach(others) { p in
                            Button { sendTo(p) } label: { Label(p.name, systemImage: "paperplane") }
                        }
                    }
                }
            } label: { Label("Teilen", systemImage: "square.and.arrow.up") }
        }
        Section {
            if let onAdd = onAddToPlaylist {
                Button { onAdd() } label: { Label("Zu Playlist hinzufügen", systemImage: "plus.circle") }
            }
            Button { app?.downloads.toggle(track) } label: {
                let dl = app?.downloads.isDownloaded(track.uri) ?? false
                Label(dl ? "Aus Offline entfernen" : "Herunterladen", systemImage: dl ? "minus.circle" : "arrow.down.circle")
            }
        }
        Section {
            Button { startRadio() } label: { Label("Song-Radio starten", systemImage: "dot.radiowaves.left.and.right") }
            // Fehlt ein Spotify-Verweis, sucht die Zielseite ihn über den Namen
            if onShowArtist != nil, !track.artist.isEmpty {
                Button { onShowArtist?() } label: { Label("Künstler*in anzeigen", systemImage: "person") }
            }
            if onShowAlbum != nil, hasAlbum {
                Button { onShowAlbum?() } label: { Label("Album anzeigen", systemImage: "square.stack") }
            }
        }
        if hasMore {
            Section {
                Menu {
                    if !track.isLocal, onSpotify {
                        Button { falscheFassung() } label: { Label("Falsche Fassung, andere spielen", systemImage: "arrow.left.arrow.right") }
                    }
                    if !track.isLocal, !track.uri.isEmpty {
                        Button { Task { await forgetCache() } } label: { Label("Falscher Song? Neu suchen", systemImage: "arrow.counterclockwise") }
                    }
                    if let onFix = onFixYTMatch {
                        Button { autoFixYTMatch() } label: { Label("Match automatisch fixen", systemImage: "wand.and.stars") }
                        Button { onFix() } label: { Label("Match von Hand fixen", systemImage: "magnifyingglass") }
                    }
                    if track.uri.hasPrefix("yt:") {
                        Button { promptRename() } label: { Label("Umbenennen", systemImage: "pencil") }
                    }
                    if !track.isLocal, onSpotify {
                        Button { openTrackInSpotify() } label: { Label("Auf Spotify öffnen", systemImage: "arrow.up.forward.app") }
                    }
                } label: { Label("Mehr", systemImage: "ellipsis.circle") }
            }
        }
        if let onRemove = onRemoveFromPlaylist {
            Section {
                Button(role: .destructive) { onRemove() } label: { Label("Aus Playlist entfernen", systemImage: "trash") }
            }
        }
    }
    private var hasMore: Bool {
        (!track.isLocal && !track.uri.isEmpty) || onFixYTMatch != nil || track.uri.hasPrefix("yt:") || (!track.isLocal && onSpotify)
    }
    private func copySpotify() {
        if let id = track.uri.split(separator: ":").last {
            UIPasteboard.general.string = "https://open.spotify.com/track/\(id)"; Haptics.tap()
        }
    }
    private func copyYouTube() async {
        guard let api = app?.api else { return }
        if let vid = await api.ytVideoId(for: track) {
            UIPasteboard.general.string = "https://www.youtube.com/watch?v=\(vid)"; Haptics.tap()
        }
    }
    private func copyArtistName() {
        UIPasteboard.general.string = "\(track.artist) - \(track.name)"; Haptics.tap(); app?.flash("Kopiert")
    }
    private func openTrackInSpotify() {
        guard let id = track.uri.split(separator: ":").last,
              let url = URL(string: "https://open.spotify.com/track/\(id)") else { return }
        UIApplication.shared.open(url)
    }
    private func forgetCache() async {
        guard let api = app?.api else { return }
        _ = await api.forgetYtCache(track.uri); Haptics.tap(); app?.flash("Cache zurückgesetzt — nächste Wiedergabe sucht neu")
    }
    private func startRadio() {
        guard let api = app?.api, let player = app?.player else { return }
        Haptics.tap(); app?.flash("Radio wird erstellt…")
        let radioName = "\(track.artist) — \(track.name)"
        player.play(tracks: [track], contextName: "Radio", contextURI: "")
        Task {
            // Lokale und YouTube-Songs starten das Radio über ihren Spotify-Eintrag
            var seed: Track? = track
            if !onSpotify { seed = await api.spotifyMatch(for: track).track }
            guard let seed, let r = try? await api.startRadio(track: seed), r.ok,
                  let puri = r.playlist_uri else {
                app?.flash("Radio konnte nicht erstellt werden")
                return
            }
            let tracks: [Track]
            if let direct = r.tracks, !direct.isEmpty {
                tracks = direct
            } else {
                tracks = ((try? await api.playlistTracks(puri))?.tracks ?? [])
            }
            guard !tracks.isEmpty else { app?.flash("Radio konnte nicht erstellt werden"); return }
            if player.current?.uri == track.uri {
                player.replaceQueueKeepingCurrent(with: tracks, contextName: r.name ?? radioName, contextURI: puri)
            } else {
                player.play(tracks: tracks, contextName: r.name ?? radioName, contextURI: puri)
            }
            app?.flash("Radio gestartet ✓")
            NotificationCenter.default.post(name: .init("discoverPlaylistsChanged"), object: nil)
        }
    }
    /// Umbenennen-Dialog (UIKit-Alert, da Menue-Content keine eigenen Sheets halten kann).
    private func promptRename() {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let keyWin = scenes.flatMap { $0.windows }.first { $0.isKeyWindow } ?? scenes.first?.windows.first
        guard var top = keyWin?.rootViewController else { return }
        while let p = top.presentedViewController { top = p }
        let ac = UIAlertController(title: "Song umbenennen", message: nil, preferredStyle: .alert)
        ac.addTextField { tf in tf.text = self.track.name; tf.placeholder = "Titel" }
        ac.addTextField { tf in tf.text = self.track.artist; tf.placeholder = "Interpret" }
        ac.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        ac.addAction(UIAlertAction(title: "Speichern", style: .default) { _ in
            let n = ac.textFields?.first?.text ?? ""
            let a = (ac.textFields?.count ?? 0) > 1 ? (ac.textFields?[1].text ?? "") : ""
            let uri = self.track.uri
            let api = self.app?.api
            Task {
                _ = await api?.renameYtFind(uri: uri, name: n, artist: a)
                DiscoverServices.app?.flash("Umbenannt ✓")
                NotificationCenter.default.post(name: .init("discoverPlaylistsChanged"), object: nil)
            }
        })
        top.present(ac, animated: true)
    }
}

// MARK: - Playlist-Kontextmenue (Long-Press + "…", geteilt)
struct PlaylistMenu: View, Equatable {
    let uri: String
    let name: String
    var isAlbum: Bool = false
    var inLibrary: Bool = true
    var onOpen: (() -> Void)? = nil
    var onDeleted: (() -> Void)? = nil
    /// Nur auf der Playlist-Seite: Abo-Stand und Teilen (brauchen deren Zustand)
    var subscribed: Bool? = nil
    var onToggleSub: (() -> Void)? = nil
    var onShare: (() -> Void)? = nil
    static func == (lhs: PlaylistMenu, rhs: PlaylistMenu) -> Bool {
        lhs.uri == rhs.uri &&
        lhs.name == rhs.name &&
        lhs.isAlbum == rhs.isAlbum &&
        lhs.inLibrary == rhs.inLibrary &&
        lhs.subscribed == rhs.subscribed &&
        (lhs.onOpen != nil) == (rhs.onOpen != nil) &&
        (lhs.onDeleted != nil) == (rhs.onDeleted != nil) &&
        (lhs.onToggleSub != nil) == (rhs.onToggleSub != nil) &&
        (lhs.onShare != nil) == (rhs.onShare != nil)
    }
    private var app: AppState? { DiscoverServices.app }
    private var isRadio: Bool { uri.hasPrefix("radio-name:") || uri.hasPrefix("radio-id:") || uri.hasPrefix("radio:") }
    private var isSpotifyPlaylist: Bool { uri.hasPrefix("spotify:playlist:") }
    // Gruppen wie im Web: Öffnen/Radio · Verwalten · Links · Löschen (rot) zuletzt
    var body: some View {
        Section {
            if let onOpen {
                Button { onOpen() } label: { Label("Öffnen", systemImage: "play.fill") }
            }
            if !isRadio, !isAlbum, isSpotifyPlaylist {
                Button { startRadio() } label: { Label("Playlist-Radio starten", systemImage: "dot.radiowaves.left.and.right") }
            }
        }
        Section {
            if isRadio {
                Button { saveRadioAsPlaylist() } label: { Label("Als Spotify-Playlist speichern", systemImage: "square.and.arrow.down") }
            } else {
                if !isAlbum, let onToggleSub, let subscribed {
                    Button { onToggleSub() } label: {
                        Label(subscribed ? "Abo beenden" : "Abonnieren", systemImage: subscribed ? "bell.slash" : "bell")
                    }
                }
                if !isAlbum, isSpotifyPlaylist {
                    Button { syncNow() } label: { Label("Jetzt synchronisieren", systemImage: "arrow.triangle.2.circlepath") }
                }
                Button { downloadAll() } label: { Label("Alle herunterladen", systemImage: "arrow.down.circle") }
                if uri.hasPrefix("navialbum:") {
                    Button { saveAlbum() } label: { Label("Als Playlist speichern", systemImage: "plus.square.on.square") }
                }
                if !isAlbum {
                    Button { copyAsOwn() } label: { Label("Als eigene Playlist kopieren", systemImage: "plus.square.on.square") }
                }
            }
        }
        Section {
            if let onShare {
                Button { onShare() } label: { Label("Playlist teilen", systemImage: "square.and.arrow.up") }
            }
            if !isRadio, !isAlbum, isSpotifyPlaylist {
                Button { copyLink() } label: { Label("Link kopieren", systemImage: "link") }
                Button { openInSpotify() } label: { Label("Auf Spotify öffnen", systemImage: "arrow.up.forward.app") }
            }
        }
        Section {
            if isRadio {
                Button(role: .destructive) { deleteRadio() } label: { Label("Radio löschen", systemImage: "trash") }
            } else if !isAlbum, inLibrary, isSpotifyPlaylist || uri.hasPrefix("ytpl:") {
                Button(role: .destructive) { confirmDelete() } label: { Label("Playlist löschen", systemImage: "trash") }
            }
        }
    }
    private func startRadio() {
        guard let app else { return }
        app.flash("Radio wird erstellt…")
        Task {
            guard let r = await app.api.startPlaylistRadio(uri: uri, name: name), r.ok,
                  let puri = r.playlist_uri else { app.flash("Radio fehlgeschlagen"); return }
            let tracks: [Track]
            if let direct = r.tracks, !direct.isEmpty {
                tracks = direct
            } else {
                tracks = ((try? await app.api.playlistTracks(puri))?.tracks ?? [])
            }
            guard !tracks.isEmpty else { app.flash("Radio fehlgeschlagen"); return }
            app.player.play(tracks: tracks, contextName: r.name ?? "Radio", contextURI: puri)
            app.flash("Radio gestartet ✓")
            NotificationCenter.default.post(name: .init("discoverPlaylistsChanged"), object: nil)
        }
    }
    private func copyAsOwn() {
        guard let app else { return }
        Task { _ = await app.api.copyPlaylist(sourceURI: uri, name: name + " (Kopie)"); app.flash("Als eigene Playlist kopiert ✓") }
    }
    private func saveAlbum() {
        guard let app else { return }
        Task {
            let ok = await app.api.saveAlbumAsPlaylist(uri)
            app.flash(ok ? "Album als Playlist gespeichert ✓" : "Speichern fehlgeschlagen")
            if ok { NotificationCenter.default.post(name: .init("discoverPlaylistsChanged"), object: nil) }
        }
    }
    private func saveRadioAsPlaylist() {
        guard let app else { return }
        Task {
            let ok = await app.api.saveRadioAsPlaylist(name: name)
            app.flash(ok ? "Als Playlist gespeichert ✓" : "Fehlgeschlagen")
            if ok { NotificationCenter.default.post(name: .init("discoverPlaylistsChanged"), object: nil) }
        }
    }
    private func deleteRadio() {
        guard let app else { return }
        Task {
            let ok = await app.api.deleteRadio(uri: uri, name: name)
            app.flash(ok ? "Radio gelöscht" : "Löschen fehlgeschlagen")
            if ok { onDeleted?(); NotificationCenter.default.post(name: .init("discoverPlaylistsChanged"), object: nil) }
        }
    }
    private func copyLink() {
        guard let id = uri.split(separator: ":").last else { return }
        UIPasteboard.general.string = "https://open.spotify.com/playlist/\(id)"; Haptics.tap(); app?.flash("Link kopiert")
    }
    private func openInSpotify() {
        guard let id = uri.split(separator: ":").last, let url = URL(string: "https://open.spotify.com/playlist/\(id)") else { return }
        UIApplication.shared.open(url)
    }
    private func syncNow() {
        guard let app else { return }
        app.flash("Synchronisiere mit Spotify…")
        Task {
            // Wie PWA: frisch von Spotify ziehen (force=1 umgeht den Server-Cache,
            // check=1 prueft lokal) -> neue Titel erscheinen. Kein Download,
            // nur YT-Link + Zuordnung vorcachen -> sofort spielbar (gestreamt).
            guard let resp = try? await app.api.playlistTracks(uri, check: true, force: true) else {
                app.flash("Sync fehlgeschlagen"); return
            }
            app.flash("Cache Titel über YouTube…")
            await app.api.prewarmPlaylist(resp.tracks)
            app.flash("Sync fertig ✓ (\(resp.tracks.count) Titel über YouTube gecacht)")
            NotificationCenter.default.post(name: .init("discoverPlaylistsChanged"), object: nil)
        }
    }
    private func downloadAll() {
        guard let app else { return }
        Task {
            guard let resp = try? await app.api.playlistTracks(uri) else { app.flash("Konnte Playlist nicht laden"); return }
            app.flash("\(resp.tracks.count) Songs werden geladen…")
            let coll = OfflineCollection(id: uri, name: name, image: resp.tracks.first?.image, kind: isAlbum ? "album" : "playlist")
            for (i, t) in resp.tracks.enumerated() { await app.downloads.download(t, collection: coll, order: i) }
        }
    }
    private func confirmDelete() {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let keyWin = scenes.flatMap { $0.windows }.first { $0.isKeyWindow } ?? scenes.first?.windows.first
        guard var top = keyWin?.rootViewController else { return }
        while let p = top.presentedViewController { top = p }
        let ac = UIAlertController(title: "Playlist löschen?", message: "„\(name)“ wird aus deiner Bibliothek entfernt.", preferredStyle: .alert)
        ac.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        ac.addAction(UIAlertAction(title: "Löschen", style: .destructive) { _ in
            let u = self.uri
            let api = self.app?.api
            let cb = self.onDeleted
            Task {
                _ = await api?.deletePlaylist(uri: u)
                await MainActor.run {
                    NotificationCenter.default.post(name: .init("discoverPlaylistsChanged"), object: nil)
                    cb?()
                }
            }
        })
        top.present(ac, animated: true)
    }
}

// MARK: - YouTube-Match fixen von Hand
/// Vorhören im Fenster „Match von Hand fixen“: eigener kleiner AVPlayer, startet bei ~45 s.
@MainActor
final class YTVorhoerer: ObservableObject {
    @Published private(set) var vid: String?
    private var player: AVPlayer?
    private var statusObs: NSKeyValueObservation?
    private var endObs: NSObjectProtocol?

    func toggle(_ vid: String, url: URL?) {
        if self.vid == vid { stop(); return }
        stop()
        guard let url else { return }
        let item = AVPlayerItem(url: url)
        let p = AVPlayer(playerItem: item)
        // Sobald bereit: in die Mitte springen und spielen (vorher nichts abspielen, sonst knackt der Anfang)
        statusObs = item.observe(\.status, options: [.new]) { [weak self] it, _ in
            let bereit = it.status == .readyToPlay
            let fehler = it.status == .failed
            let d = it.duration.seconds
            Task { @MainActor in
                guard let self, self.player === p else { return }
                if fehler { self.stop(); return }
                guard bereit else { return }
                self.statusObs = nil
                if d.isFinite, d > 60 {
                    p.seek(to: CMTime(seconds: min(45, d * 0.3), preferredTimescale: 600)) { _ in
                        Task { @MainActor in if self.player === p { p.play() } }
                    }
                } else {
                    p.play()
                }
            }
        }
        endObs = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.stop() }
        }
        player = p
        self.vid = vid
    }

    func stop() {
        player?.pause()
        player = nil
        statusObs = nil
        if let e = endObs { NotificationCenter.default.removeObserver(e) }
        endObs = nil
        vid = nil
    }
}

/// Oben das jetzt zugeordnete Video, darunter andere Treffer mit Kanal, Länge, Art (Song/Video/Live)
/// und Vorhören. Ins Suchfeld passt auch ein YouTube-Link. Auswahl = fester Override auf dem Server,
/// das alte Video kommt dort auf die Negativliste des Songs; läuft der Song gerade, startet er neu.
struct YTMatchSheet: View {
    let track: Track
    @EnvironmentObject var app: AppState
    @EnvironmentObject var player: PlayerController
    @Environment(\.dismiss) private var dismiss
    @StateObject private var hoer = YTVorhoerer()
    @State private var aktuell: YTFixKandidat?
    @State private var cands: [YTFixKandidat] = []
    @State private var titel = "Andere Treffer"
    @State private var fehler: String?
    @State private var query = ""
    @State private var loading = true
    @State private var busy = false
    @State private var searchTask: Task<Void, Never>?
    @State private var hauptPausiert = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                VStack(spacing: 2) {
                    Text(track.name).font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.text).lineLimit(1)
                    Text(track.artist + (track.durationSec > 0 ? " · " + durStr(Int(track.durationSec)) : ""))
                        .font(.system(size: 13)).foregroundStyle(Theme.sub).lineLimit(1)
                }.padding(.top, 6)
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.sub)
                    TextField("Anders suchen oder YouTube-Link einfügen…", text: $query)
                        .foregroundStyle(Theme.text)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .submitLabel(.search)
                        .onSubmit { laden(sofort: true) }
                        .onChange(of: query) { _ in laden(sofort: false) }
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.sub) }
                    }
                }.padding(10).background(Theme.input).clipShape(RoundedRectangle(cornerRadius: 8)).padding(.horizontal)

                if loading {
                    Spacer(); LoadingView(); Spacer()
                } else if let fehler {
                    Spacer(); Text(fehler).foregroundStyle(Theme.mute).multilineTextAlignment(.center).padding(); Spacer()
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            if let a = aktuell {
                                kopf("Jetzt zugeordnet")
                                row(a, istAktuell: true)
                            } else if query.isEmpty {
                                kopf("Noch nichts zugeordnet")
                            }
                            kopf(titel)
                            if cands.isEmpty {
                                Text("Keine Treffer").foregroundStyle(Theme.mute).padding()
                            }
                            ForEach(cands) { c in
                                Button { setMatch(c.videoId) } label: { row(c, istAktuell: false) }
                                    .buttonStyle(.pressable)
                                Divider().background(Theme.input)
                            }
                        }
                    }
                }
            }
            .background(Theme.bg)
            .navigationTitle("Match von Hand fixen").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Fertig") { dismiss() }.foregroundStyle(Theme.accent) } }
        }
        .task { laden(sofort: true) }
        .onDisappear {
            hoer.stop()
            if hauptPausiert { hauptPausiert = false; player.resume() }
        }
    }

    @ViewBuilder private func kopf(_ s: String) -> some View {
        Text(s.uppercased()).font(.system(size: 11, weight: .bold)).tracking(0.6)
            .foregroundStyle(Theme.sub).padding(.horizontal).padding(.top, 14).padding(.bottom, 4)
    }

    @ViewBuilder private func tag(_ s: String, hell: Bool = false) -> some View {
        Text(s).font(.system(size: 10, weight: .semibold))
            .foregroundStyle(hell ? Color.black : Theme.sub)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(hell ? Theme.accent : Theme.input).clipShape(Capsule())
    }

    @ViewBuilder private func row(_ c: YTFixKandidat, istAktuell: Bool) -> some View {
        HStack(spacing: 10) {
            Artwork(url: c.thumb, size: 48, corner: 4).opacity(c.schwach ? 0.55 : 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(c.title ?? c.videoId).font(.system(size: 15)).foregroundStyle(Theme.text).lineLimit(1)
                Text([c.kanal ?? "", (c.dauer ?? 0) > 0 ? durStr(c.dauer ?? 0) : ""].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 12)).foregroundStyle(Theme.sub).lineLimit(1)
                HStack(spacing: 4) {
                    tag(c.art ?? "Video", hell: c.art == "Song")
                    if c.isrc_hit == true { tag("Gleiche Aufnahme", hell: true) }
                    if istAktuell && c.override == true { tag("von Hand") }
                    if c.abgelehnt == true { tag("abgelehnt") }
                    if c.dauer_passt == false { tag("Länge passt nicht") }
                }
            }.opacity(c.schwach ? 0.55 : 1)
            Spacer(minLength: 4)
            Button { vorhoeren(c.videoId) } label: {
                Image(systemName: hoer.vid == c.videoId ? "stop.fill" : "play.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(hoer.vid == c.videoId ? Color.black : Theme.text)
                    .frame(width: 34, height: 34)
                    .background(hoer.vid == c.videoId ? Theme.accent : Theme.input)
                    .clipShape(Circle())
            }.buttonStyle(.plain).accessibilityLabel("Vorhören")
        }
        .padding(.vertical, 8).padding(.horizontal)
        .background(istAktuell ? Theme.accent.opacity(0.10) : Color.clear)
        .contentShape(Rectangle())
    }

    private func durStr(_ s: Int) -> String { String(format: "%d:%02d", s / 60, s % 60) }

    private func istLink(_ q: String) -> Bool {
        q.contains("youtu") || q.range(of: "^[A-Za-z0-9_-]{11}$", options: .regularExpression) != nil
    }

    private func laden(sofort: Bool) {
        searchTask?.cancel()
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        searchTask = Task {
            if !sofort { try? await Task.sleep(nanoseconds: 450_000_000) }
            if Task.isCancelled { return }
            hoer.stop()
            loading = true
            let r: YTFixResponse?
            if q.isEmpty { r = await app.api.ytFixKandidaten(track) }
            else if istLink(q) { r = await app.api.ytFixKandidaten(track, link: q) }
            else { r = await app.api.ytFixKandidaten(track, q: q) }
            if Task.isCancelled { return }
            loading = false
            guard let r, r.ok == true else { fehler = r?.error ?? "Suche fehlgeschlagen"; return }
            fehler = nil
            aktuell = q.isEmpty ? r.aktuell : aktuell
            cands = r.kandidaten ?? []
            titel = r.link == true ? "Video aus dem Link" : (q.isEmpty ? "Andere Treffer" : "Suchergebnisse")
        }
    }

    private func vorhoeren(_ vid: String) {
        Haptics.tap()
        if hoer.vid != vid, player.isPlaying { hauptPausiert = true; player.pause() }
        hoer.toggle(vid, url: app.api.absoluteURL("/api/yt/stream/" + vid))
    }

    private func setMatch(_ vid: String) {
        guard !busy else { return }
        busy = true; Haptics.tap()
        Task {
            let ok = await app.api.ytOverride(uri: track.uri, videoId: vid)
            busy = false
            if ok {
                hoer.stop()
                hauptPausiert = false
                let laeuft = player.current?.uri == track.uri
                if laeuft { player.reloadCurrent() }
                app.flash(laeuft ? "Zugeordnet, spielt jetzt ✓" : "Zugeordnet ✓")
                dismiss()
            } else {
                app.flash("Zuordnen fehlgeschlagen")
            }
        }
    }
}

// MARK: - Account-Avatar
struct AvatarCircle: View {
    let name: String
    var color: String? = nil          // Profilfarbe (Hex) -> Gradient wie in der PWA
    var size: CGFloat = 38
    var body: some View {
        let letter = String(name.prefix(1)).uppercased()
        Circle()
            .fill(LinearGradient(colors: avatarGradient(color),
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: size, height: size)
            .overlay(Text(letter.isEmpty ? "?" : letter)
                .font(.system(size: size * 0.42, weight: .bold)).foregroundStyle(.white))
    }
}

/// Gradient aus der Profilfarbe (hell oben-links -> dunkler unten-rechts), genau
/// wie das Avatar in der PWA. Ohne/ungueltige Farbe: das bisherige Gold.
func avatarGradient(_ hex: String?) -> [Color] {
    guard let hex = hex, let base = Color(hex: hex) else {
        return [Color(hex6: 0xCBA552), Color(hex6: 0x7E6326)]
    }
    let h = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
    guard h.count == 6, let v = UInt64(h, radix: 16) else { return [base, base] }
    let f = 0.55
    let dark = Color(red: Double((v >> 16) & 0xff) * f / 255,
                     green: Double((v >> 8) & 0xff) * f / 255,
                     blue: Double(v & 0xff) * f / 255)
    return [base, dark]
}

// MARK: - Home
struct HomeView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject private var router: TabRouter
    @State private var home: HomeResponse?
    @State private var recents: [HomeItem] = []
    @State private var filter = "all"
    @State private var showAccount = false
    @Namespace private var zoom
    @State private var laufFrei = false
    @State private var entFrei = false
    @State private var laufBusy = false
    @State private var entBusy = false
    @State private var laufCover: [String] = []
    @State private var entCover: [String] = []
    @State private var laufFarbe: Color?
    @State private var entFarbe: Color?
    @State private var houseFrei = false
    @State private var houseBusy = false
    @State private var houseCover: [String] = []
    @State private var houseFarbe: Color?
    @State private var chartsFrei = false
    @State private var chartsBusy = false
    @State private var chartsCover: [String] = []
    @State private var chartsFarbe: Color?
    @State private var fdFrei = false
    @State private var fdBusy = false
    @State private var fdCover: [String] = []
    @State private var fdFarbe: Color?
    @State private var laufLaeuft: String?          // "lauf" | "entdecker" | "house" | "charts" | nil: welche Karte gerade spielt
    @State private var musikSpielt = false          // irgendeine Musik läuft: dann pulsiert kein Dreieck
    @State private var laufFehler: String?
    @State private var laufFehlerTitel = PlayerController.laufName
    @State private var rueckblick: Rueckblick?
    @State private var zeigeRueckblick = false
    @ObservedObject private var special = SpecialTheme.shared

    private var greetingText: String {
        if let g = special.greeting { return g }
        // Spotifys Gruß hängt an einer fremden Zeitzone, nachts stand dort „Guten Abend“
        let h = Calendar.current.component(.hour, from: Date())
        // Kein „Gute Nacht“ (sagt man beim Schlafengehen): spät und nachts „Guten Abend“
        let g = (5..<11).contains(h) ? "Guten Morgen" : (11..<17).contains(h) ? "Guten Tag" : "Guten Abend"
        let n = home?.user_name ?? app.profile?.name ?? ""
        return n.isEmpty ? g : "\(g) \(n)"
    }
    private var quick: [HomeItem] {
        let q = home?.quick ?? []
        let filtered = filter == "all" ? q : q.filter { ($0.type ?? "") == filter }
        return Array(filtered.prefix(8))
    }

    var body: some View {
        NavigationStack(path: $router.home) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    // Header
                    HStack(alignment: .center) {
                        Text(greetingText).font(.system(size: 28, weight: .heavy))
                            .foregroundStyle(Theme.text).lineLimit(2)
                        Spacer(minLength: 8)
                        Button { showAccount = true } label: {
                            AvatarCircle(name: app.profile?.name ?? "?", color: app.profile?.color)
                        }.buttonStyle(.pressable)
                    }.padding(.horizontal).padding(.top, 8)

                    // Filter-Pills
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach([("all","Alle"),("playlist","Playlists"),("artist","Künstler*innen"),("album","Alben")], id: \.0) { f in
                                Pill(text: f.1, active: filter == f.0) { filter = f.0 }
                            }
                        }.padding(.horizontal)
                    }

                    // Einfach hören: groß und ganz oben (Server-Wiki `einfach-hoeren`)
                    if laufFrei {
                        LaufKarte(titel: "Keine Ahnung, was du hören sollst?", ent: false, covers: laufCover, farbe: laufFarbe,
                                  busy: laufBusy, laeuft: laufLaeuft == "lauf", ruhig: musikSpielt) {
                            guard !laufBusy else { return }
                            laufBusy = true
                            Task {
                                let f = await app.player.startLauf()
                                laufFehlerTitel = PlayerController.laufName
                                laufFehler = f
                                laufBusy = false
                            }
                        }.padding(.horizontal)
                        // Nur Neues: darunter, grün getönt mit Funken (Server-Wiki `einfach-hoeren` Abschnitt 9)
                        if entFrei {
                            LaufKarte(titel: "Nur Neues", ent: true, covers: entCover, farbe: entFarbe,
                                      busy: entBusy, laeuft: laufLaeuft == "entdecker", ruhig: musikSpielt) {
                                guard !entBusy else { return }
                                entBusy = true
                                Task {
                                    let f = await app.player.startLauf(modus: "entdecker")
                                    laufFehlerTitel = PlayerController.entName
                                    laufFehler = f
                                    entBusy = false
                                }
                            }.padding(.horizontal)
                        }
                        // House & Dance: darunter, violett getönt (Server-Wiki `einfach-hoeren` Abschnitt 10, 13.12.2026)
                        if houseFrei {
                            LaufKarte(titel: PlayerController.houseName, ent: false, lila: true, covers: houseCover, farbe: houseFarbe,
                                      busy: houseBusy, laeuft: laufLaeuft == "house", ruhig: musikSpielt) {
                                guard !houseBusy else { return }
                                houseBusy = true
                                Task {
                                    let f = await app.player.startLauf(modus: "house")
                                    laufFehlerTitel = PlayerController.houseName
                                    laufFehler = f
                                    houseBusy = false
                                }
                            }.padding(.horizontal)
                        }
                        // Charts: was diese Woche auf 1LIVE, 1LIVE DIGGI, SWR3, DASDING und Radio Regenbogen lief, rot getönt (18.12.2026)
                        if chartsFrei {
                            LaufKarte(titel: PlayerController.chartsName, ent: false, rot: true, covers: chartsCover, farbe: chartsFarbe,
                                      busy: chartsBusy, laeuft: laufLaeuft == "charts", ruhig: musikSpielt) {
                                guard !chartsBusy else { return }
                                chartsBusy = true
                                Task {
                                    let f = await app.player.startLauf(modus: "charts")
                                    laufFehlerTitel = PlayerController.chartsName
                                    laufFehler = f
                                    chartsBusy = false
                                }
                            }.padding(.horizontal)
                        }
                        // Für dich: Song für Song neu geplant, türkis getönt (19.12.2026)
                        if fdFrei {
                            LaufKarte(titel: PlayerController.fdName, ent: false, tuerkis: true, covers: fdCover, farbe: fdFarbe,
                                      busy: fdBusy, laeuft: laufLaeuft == "fuerdich", ruhig: musikSpielt) {
                                guard !fdBusy else { return }
                                fdBusy = true
                                Task {
                                    let f = await app.player.startLauf(modus: "fuerdich")
                                    laufFehlerTitel = PlayerController.fdName
                                    laufFehler = f
                                    fdBusy = false
                                }
                            }.padding(.horizontal)
                        }
                    }

                    // Sonderkarte (nur wenn das Sonderdesign eine mitbringt)
                    if let c = special.card, let u = c.uri, !u.isEmpty {
                        SpecialCardView(card: c, uri: u).padding(.horizontal)
                    }

                    // Quick-Grid (4x2)
                    if home == nil {
                        SkeletonRows(rows: 8)
                    } else {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                            ForEach(quick) { item in
                                NavigationLink(value: item) {
                                    HStack(spacing: 12) {
                                        Group {
                                            if let m = item.mosaic, m.count == 4 {
                                                MosaicArtwork(urls: m, size: 56, corner: 0)
                                            } else {
                                                Artwork(url: item.image, size: 56, corner: 0)
                                            }
                                        }.zoomQuelle(item.uri)
                                        Text(item.name).font(.system(size: 14, weight: .bold))
                                            .foregroundStyle(Theme.text).lineLimit(2)
                                            .multilineTextAlignment(.leading).padding(.trailing, 12)
                                        Spacer(minLength: 0)
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 56, maxHeight: 56, alignment: .leading)
                                    .background(Color.white.opacity(0.07)).clipShape(RoundedRectangle(cornerRadius: 6))
                                }.buttonStyle(.pressable)
                            }
                        }.padding(.horizontal)
                    }

                    // Jahresrückblick (Dezember/Januar, Server-Wiki `statistik`)
                    if let rb = rueckblick, rb.zeigen {
                        RueckblickKarte(d: rb, oeffnen: { zeigeRueckblick = true },
                                        abspielen: { rbAbspielen(rb.playlist, "Dein \(rb.jahrText)") })
                            .padding(.horizontal)
                    }

                    // Zuletzt (aus eigenem Verlauf — zuverlaessig)
                    if !recents.isEmpty {
                        HomeRow(title: "Zuletzt", subtitle: nil, items: recents)
                    }
                    // Spotify-Home-Sektionen — kaputte "Zuletzt"-Sektion + Items ohne Cover rausfiltern
                    ForEach((home?.sections ?? []).filter { $0.title != "Zuletzt" && $0.title != "Zuletzt gespielt" }) { sec in
                        let items = sec.items.filter { !($0.image ?? "").isEmpty || $0.mosaic?.count == 4 }
                        if !items.isEmpty {
                            HomeRow(title: sec.title, subtitle: sec.subtitle, items: items)
                        }
                    }
                }.padding(.bottom, 130)
                .animation(.easeOut(duration: 0.25), value: home == nil)
                .animation(Motion.quick, value: filter)
            }
            .scrollContentBackground(.hidden)
            .background(
                ZStack {
                    Theme.bg
                    LinearGradient(stops: [
                        .init(color: Color(red: 70/255, green: 90/255, blue: 120/255).opacity(0.35), location: 0),
                        .init(color: .clear, location: 0.33)],
                        startPoint: .top, endPoint: .bottom)
                }.ignoresSafeArea()
            )
            .navigationBarHidden(true)
            .trackTargetDestination()
            .navigationDestination(for: HomeItem.self) { item in
                Group {
                    if (item.type ?? "") == "show" || item.uri.contains(":show:") {
                        PodcastView(uri: item.uri, title: item.name, image: item.image)
                    } else if (item.type ?? "") == "artist" || item.uri.contains(":artist:") {
                        ArtistView(uri: item.uri, name: item.name, image: item.image)
                    } else {
                        TrackListView(uri: item.uri, title: item.name, image: item.image, isAlbum: item.type == "album")
                    }
                }.zoomZiel(item.uri)
            }
        }
        .environment(\.zoomNS, zoom)
        .sheet(isPresented: $showAccount) { AccountSheet() }
        .sheet(isPresented: $zeigeRueckblick) {
            if let rb = rueckblick {
                RueckblickSheet(d: rb, oeffne: { uri, name in
                    zeigeRueckblick = false
                    // Erst nach dem Schließen schieben, sonst verschluckt SwiftUI den Schritt
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                        router.home.append(HomeItem(uri: uri, name: name, image: nil, sub: nil, type: "playlist"))
                    }
                }, abspielen: {
                    zeigeRueckblick = false
                    rbAbspielen(rb.playlist, "Dein \(rb.jahrText)")
                })
            }
        }
        .alert(laufFehlerTitel, isPresented: Binding(get: { laufFehler != nil }, set: { if !$0 { laufFehler = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(laufFehler ?? "") }
        .task { await loadHome() }
        .refreshable { await loadHome() }
        // Nur diese drei Werte beobachten (nicht den ganzen Player, der sonst jede halbe Sekunde neu zeichnet)
        .onReceive(app.player.$isPlaying.combineLatest(app.player.$laufSitzung, app.player.$laufModus)
            .map { spielt, sitzung, modus -> String? in
                guard spielt, sitzung != nil else { return nil }
                return ["entdecker", "house", "charts", "fuerdich"].contains(modus ?? "") ? modus : "lauf"
            }.removeDuplicates()) { laufLaeuft = $0 }
        .onReceive(app.player.$isPlaying.removeDuplicates()) { musikSpielt = $0 }
    }
    private func loadHome() async {
        Task { @MainActor in
            let st = await app.api.laufStatus()
            laufFrei = st?.frei ?? false
            entFrei = laufFrei && (st?.entdecker ?? false)
            houseFrei = laufFrei && (st?.house ?? false)
            houseCover = st?.house_covers ?? []
            houseFarbe = st?.house_farbe.flatMap { Color(hexString: $0) }
            chartsFrei = laufFrei && (st?.charts ?? false)
            chartsCover = st?.charts_covers ?? []
            chartsFarbe = st?.charts_farbe.flatMap { Color(hexString: $0) }
            fdFrei = laufFrei && (st?.fuerdich ?? false)
            fdCover = st?.fuerdich_covers ?? []
            fdFarbe = st?.fuerdich_farbe.flatMap { Color(hexString: $0) }
            laufCover = st?.covers ?? []
            entCover = st?.entdecker_covers ?? []
            laufFarbe = st?.farbe.flatMap { Color(hexString: $0) }
            entFarbe = st?.entdecker_farbe.flatMap { Color(hexString: $0) }
        }
        Task { @MainActor in
            if let rb = await app.api.rueckblick() { rueckblick = rb }
        }
        // 1) Cache sofort zeigen
        if home == nil { home = app.cacheGet("home", HomeResponse.self) }
        if recents.isEmpty { recents = app.cacheGet("recents", [HomeItem].self) ?? [] }
        // 2) Frisch nachladen + Cache aktualisieren (taucht beim Zurueckkommen auf)
        if let h = try? await app.api.home() { home = h; app.cacheSet("home", h) }
        // Offline ohne Cache: leeren Zustand setzen statt ewig "Lädt..."
        if home == nil { home = HomeResponse(greeting: nil, user_name: nil, country: nil, quick: [], sections: []) }
        // Recents: zuerst Spotify-recents, sonst aus dem lokalen Verlauf bauen (zuverlaessig)
        if let r = try? await app.api.recents(), !r.isEmpty {
            recents = r; app.cacheSet("recents", r)
        } else if let hist = try? await app.api.history(), !hist.isEmpty {
            recents = recentsFromHistory(hist); app.cacheSet("recents", recents)
        }
    }

    private func rbAbspielen(_ uri: String, _ name: String) {
        Task {
            if let r = try? await app.api.playlistTracks(uri), !r.tracks.isEmpty {
                app.player.play(tracks: r.tracks, startAt: 0, contextName: r.name ?? name, contextURI: uri)
            }
        }
    }

    /// Baut "Zuletzt geöffnet" aus dem Verlauf: zuletzt geoeffnete Playlists/Alben/Kuenstler/Podcasts.
    private func recentsFromHistory(_ hist: [HistoryEntry]) -> [HomeItem] {
        var seen = Set<String>(); var out: [HomeItem] = []
        for e in hist {
            let uri = (e.context_uri?.isEmpty == false) ? e.context_uri! : e.uri
            guard !seen.contains(uri),
                  uri.contains(":playlist:") || uri.contains(":album:") || uri.contains(":artist:") || uri.contains(":show:")
            else { continue }
            seen.insert(uri)
            let type = uri.contains(":album:") ? "album" : uri.contains(":artist:") ? "artist"
                     : uri.contains(":show:") ? "show" : "playlist"
            let name = (e.context_name?.isEmpty == false) ? e.context_name! : e.name
            out.append(HomeItem(uri: uri, name: name, image: e.image, sub: nil, type: type))
            if out.count >= 15 { break }
        }
        return out
    }
}

/// Karten „Keine Ahnung, was du hören sollst?“ und „Nur Neues“ oben auf der Startseite, wie im Web
/// (05.12.2026, Max wählte Entwurf „M“): Farbe aus dem vordersten Cover (rechnet der Server), drei Cover
/// gefächert, Griff am rechten Rand mit gefülltem Dreieck, das pulsiert. Spielt der Modus gerade, tanzen
/// dort die Balken des gewählten App-Logos. „Nur Neues“ ist grün getönt und hat Funken.
struct LaufKarte: View {
    let titel: String
    let ent: Bool
    var lila: Bool = false         // House & Dance: violett statt grün
    var rot: Bool = false          // Charts: rot
    var tuerkis: Bool = false      // Für dich: türkis
    let covers: [String]
    let farbe: Color?
    let busy: Bool
    let laeuft: Bool
    var ruhig: Bool = false        // läuft gerade irgendeine Musik, pulsiert das Dreieck nicht
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var wenigBewegung
    private var gruen: Color { tuerkis ? Color(hex6: 0x7FE6F2) : rot ? Color(hex6: 0xFF8A73) : lila ? Color(hex6: 0xC69CFF) : Color(hex6: 0x1ED760) }   // Akzent des Griffs
    private var akzent: Bool { ent || lila || rot || tuerkis }
    private var c: Color { farbe ?? Color(hex6: ent ? 0x1F5A4D : lila ? 0x4A2D6B : rot ? 0x6B2A24 : tuerkis ? 0x1D4F5E : 0x3B3B3B) }
    var body: some View {
        Button(action: action) {
            HStack(spacing: 0) {
                faecher
                Text(titel).font(.system(size: 18, weight: .bold)).tracking(-0.3)
                    .foregroundStyle(.white).multilineTextAlignment(.leading).lineLimit(3).minimumScaleFactor(0.85)
                    .shadow(color: .black.opacity(0.35), radius: 6, y: 1)
                    .padding(.leading, covers.isEmpty ? 4 : 10).padding(.trailing, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                griff
            }
            .padding(.leading, 14)
            .frame(height: 112)
            .background(hintergrund)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(laeuft ? AnyShapeStyle((akzent ? gruen : .white).opacity(0.45))
                                         : AnyShapeStyle(LinearGradient(colors: [.white.opacity(0.14), .white.opacity(0.03)],
                                                                        startPoint: .top, endPoint: .bottom)), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.35), radius: 14, y: 8)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(titel)
        .accessibilityIdentifier(ent ? "home.nurneues" : lila ? "home.house" : rot ? "home.charts" : tuerkis ? "home.fuerdich" : "home.lauf")
    }

    private var hintergrund: some View {
        ZStack {
            Color(hex6: 0x1B1B1B)
            LinearGradient(stops: [.init(color: c, location: 0), .init(color: c.opacity(0.5), location: 0.42),
                                   .init(color: c.opacity(0), location: 0.88)],
                           startPoint: UnitPoint(x: 0, y: 0.3), endPoint: UnitPoint(x: 1, y: 0.7))
            RadialGradient(colors: [.white.opacity(0.10), .clear], center: UnitPoint(x: 0.05, y: -0.2), startRadius: 0, endRadius: 170)
            Korn().opacity(0.07).blendMode(.overlay).allowsHitTesting(false)
        }
    }

    /// Drei Cover gefächert, das vorderste (erstes im Feld) liegt oben und bestimmt die Farbe.
    @ViewBuilder private var faecher: some View {
        if !covers.isEmpty {
            let lage: [(x: CGFloat, dreh: Double, dunkel: Double)] = [(0, -12, 0), (18, -1, 0.14), (42, 13, 0.28)]
            ZStack(alignment: .topLeading) {
                ForEach(Array(Array(covers.prefix(3).enumerated()).reversed()), id: \.offset) { i, u in
                    Artwork(url: u, size: 74, corner: 5)
                        .overlay(Color.black.opacity(lage[i].dunkel).clipShape(RoundedRectangle(cornerRadius: 5)))
                        .overlay(LinearGradient(colors: [.white.opacity(0.16), .clear], startPoint: .topLeading, endPoint: UnitPoint(x: 0.5, y: 0.45))
                            .clipShape(RoundedRectangle(cornerRadius: 5)))
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.white.opacity(0.10), lineWidth: 1))
                        .shadow(color: .black.opacity(0.45 + 0.05 * Double(2 - i)), radius: 8 + 3 * CGFloat(2 - i), y: 5 + 2 * CGFloat(2 - i))
                        .rotationEffect(.degrees(lage[i].dreh))
                        .offset(x: lage[i].x, y: 8)
                }
            }
            .frame(width: 116, height: 90, alignment: .topLeading)
        }
    }

    /// Griff am rechten Rand: die ganze Seite ist der Knopf.
    private var griff: some View {
        ZStack {
            LinearGradient(colors: akzent ? [gruen.opacity(0.34), gruen.opacity(0.16)] : [.white.opacity(0.16), .white.opacity(0.07)],
                           startPoint: .top, endPoint: .bottom)
            HStack {
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: (akzent ? gruen : .white).opacity(akzent ? 0.6 : 0.24), location: 0.3),
                                       .init(color: (akzent ? gruen : .white).opacity(akzent ? 0.6 : 0.24), location: 0.7), .init(color: .clear, location: 1)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(width: 1).padding(.vertical, 12)
                Spacer(minLength: 0)
            }
            if ent {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "sparkle").font(.system(size: 13, weight: .bold))
                    Image(systemName: "sparkle").font(.system(size: 7, weight: .bold)).offset(x: -16, y: 13).opacity(0.7)
                    Circle().frame(width: 2.5, height: 2.5).offset(x: -2, y: 22).opacity(0.6)
                }
                .foregroundStyle(gruen).shadow(color: gruen.opacity(0.6), radius: 3)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(.top, 8).padding(.trailing, 8)
            }
            if busy {
                ProgressView().tint(akzent ? gruen : .white)
            } else if laeuft {
                LaufBalken(bewegt: !wenigBewegung)
            } else {
                Pochen(an: !wenigBewegung && !ruhig) {
                    Image(systemName: "play.fill").font(.system(size: 24))
                        .foregroundStyle(akzent ? gruen : .white)
                        .shadow(color: (akzent ? gruen : .white).opacity(akzent ? 0.55 : 0.35), radius: 6)
                        .offset(x: 2)
                }
            }
        }
        .frame(width: 72)
    }
}

/// Pulsiert wie ein Herzschlag: zweimal kurz, dann Pause (1,25 s je Runde, wie im Web).
private struct Pochen<Inhalt: View>: View {
    let an: Bool
    @ViewBuilder let inhalt: () -> Inhalt
    var body: some View {
        if an {
            inhalt().keyframeAnimator(initialValue: 1.0, repeating: true) { v, s in
                v.scaleEffect(s)
            } keyframes: { _ in
                KeyframeTrack {
                    CubicKeyframe(1.24, duration: 0.125)
                    CubicKeyframe(0.98, duration: 0.125)
                    CubicKeyframe(1.15, duration: 0.125)
                    CubicKeyframe(1.0, duration: 0.2)
                    LinearKeyframe(1.0, duration: 0.675)
                }
            }
        } else {
            inhalt()
        }
    }
}

/// Die fünf Balken des gewählten App-Logos, tanzen, solange der Modus spielt.
private struct LaufBalken: View {
    let bewegt: Bool
    @State private var hoch = false
    private let dauer: [Double] = [0.8, 1.05, 0.7, 0.95, 0.85]
    private let ruhe: [CGFloat] = [0.4, 0.75, 1.0, 0.55, 0.8]
    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<5, id: \.self) { i in
                Capsule().fill(AppLogo.balkenStil(i))
                    .frame(width: 4, height: 34)
                    .scaleEffect(y: bewegt ? (hoch ? 1.0 : 0.3) : ruhe[i])
                    .animation(bewegt ? .easeInOut(duration: dauer[i]).repeatForever(autoreverses: true).delay(Double(i) * 0.12) : nil, value: hoch)
            }
        }
        .frame(height: 36)
        .onAppear { hoch = true }
    }
}

/// Feines Korn über der Karte (feste Punkte, damit es beim Neuzeichnen nicht flimmert).
private struct Korn: View {
    var body: some View {
        Canvas { ctx, size in
            var x: UInt32 = 2463534242
            func zufall() -> CGFloat { x ^= x << 13; x ^= x >> 17; x ^= x << 5; return CGFloat(x % 10000) / 10000 }
            let n = Int(size.width * size.height / 40)
            for _ in 0..<n {
                let p = CGRect(x: zufall() * size.width, y: zufall() * size.height, width: 1, height: 1)
                ctx.fill(Path(p), with: .color(.white.opacity(Double(zufall()))))
            }
        }
    }
}

/// Horizontale Reihe grosser Cover-Karten (Home-Sektion).
struct HomeRow: View {
    let title: String
    let subtitle: String?
    let items: [HomeItem]
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 22, weight: .heavy)).foregroundStyle(Theme.text)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal)
            if let s = subtitle, !s.isEmpty {
                Text(s).font(.system(size: 13)).foregroundStyle(Theme.sub)
                    .lineLimit(2).padding(.horizontal)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(items) { it in
                        NavigationLink(value: it) { BigCard(item: it).zoomQuelle(it.uri) }.buttonStyle(.pressable)
                            .contextMenu {
                                if it.uri.hasPrefix("spotify:playlist:") || it.uri.hasPrefix("spotify:album:") {
                                    PlaylistMenu(uri: it.uri, name: it.name, isAlbum: it.type == "album", inLibrary: false).equatable()
                                }
                            }
                    }
                }.padding(.horizontal)
            }
        }
    }
}

/// Vier Songcover als ein Bild, für die Playlists aus dem Hörverhalten.
struct MosaicArtwork: View {
    let urls: [String]
    var size: CGFloat = 150
    var corner: CGFloat = 6
    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(0..<2, id: \.self) { col in
                        Artwork(url: urls[row * 2 + col], size: size / 2, corner: 0)
                    }
                }
            }
        }
        .frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: corner))
    }
}

struct BigCard: View {
    let item: HomeItem
    var body: some View {
        let circle = (item.type ?? "") == "artist"
        VStack(alignment: .leading, spacing: 6) {
            Group {
                if let m = item.mosaic, m.count == 4 {
                    MosaicArtwork(urls: m)
                } else {
                    Artwork(url: item.image, size: 150, corner: circle ? 75 : 6)
                }
            }
            .shadow(color: .black.opacity(0.35), radius: 8, y: 8)
            Text(item.name).font(.system(size: 14, weight: .bold))
                .foregroundStyle(Theme.text).lineLimit(1)
            if let sub = item.sub, !sub.isEmpty {
                Text(sub).font(.system(size: 12)).foregroundStyle(Theme.sub).lineLimit(1)
            }
        }.frame(width: 150, alignment: .leading)
    }
}

// MARK: - Account
/// Manuelles App-Update + Rollback — fuer ALLE User (auch ohne Admin/Konsole).
/// Automatisch slot-korrekt: der updater fragt /api/app/versions mit dem OTA-Slot
/// der installierten IPA ab (iPhone #2 -> slot=2), die Buttons installieren also
/// die zum jeweiligen Geraet passende, mit dem richtigen Cert signierte IPA.
struct AppUpdateCard: View {
    @EnvironmentObject var app: AppState
    @StateObject private var updater = AppUpdater()
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Installiert").font(.system(size: 14)).foregroundStyle(Theme.text)
                Spacer()
                Text("v\(AppUpdater.installedVersion)").font(.system(size: 13)).foregroundStyle(Theme.sub)
            }.padding(.horizontal)
            if updater.hasUpdate, let l = updater.latest {
                Button { updater.open(l) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.down.circle.fill")
                        Text("Neue Version v\(l.version) installieren").font(.system(size: 15, weight: .semibold))
                        Spacer()
                    }.foregroundStyle(.black).padding(.vertical, 11).padding(.horizontal, 14)
                        .background(Theme.accent).clipShape(RoundedRectangle(cornerRadius: 10))
                }.buttonStyle(.pressable).padding(.horizontal)
            } else if updater.loaded {
                Text("Du bist auf dem neuesten Stand.").font(.caption2).foregroundStyle(Theme.mute).padding(.horizontal)
            }
            if updater.versions.count > 1 {
                Text("Frühere Versionen (Rollback):").font(.caption2).foregroundStyle(Theme.mute).padding(.horizontal).padding(.top, 4)
                ForEach(updater.versions) { v in
                    if v.build != String(AppUpdater.installedBuild) {
                        Button { updater.open(v) } label: {
                            HStack {
                                Text("v\(v.version)").font(.system(size: 14)).foregroundStyle(Theme.text)
                                Spacer()
                                Text("installieren").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.accent)
                            }.padding(.vertical, 9).padding(.horizontal, 12)
                                .background(Theme.input).clipShape(RoundedRectangle(cornerRadius: 9))
                        }.buttonStyle(.pressable).padding(.horizontal)
                    }
                }
            }
            Text("Updates kommen über deinen eigenen Signier-Server. Rollback installiert eine ältere Version drüber (Daten bleiben).")
                .font(.caption2).foregroundStyle(Theme.mute).padding(.horizontal).padding(.top, 2)
        }
        .task { await updater.check(api: app.api, prompt: false) }
    }
}

struct AccountSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var profiles: [Profile] = []
    @State private var showSettings = false
    @State private var showConsole = false
    @State private var showSleep = false

    private var isAdmin: Bool { app.profile?.is_admin == true }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 14) {
                        AvatarCircle(name: app.profile?.name ?? "?", color: app.profile?.color, size: 56)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(app.profile?.name ?? "Profil").font(.title3.bold()).foregroundStyle(Theme.text)
                            Text(isAdmin ? "Admin" : "User").font(.caption).foregroundStyle(Theme.accent)
                        }
                    }.padding(.horizontal).padding(.top, 8).padding(.bottom, 6)

                    if profiles.count > 1 {
                        AccountHeader("PROFIL WECHSELN")
                        ForEach(profiles) { p in
                            Button { app.switchProfile(p); dismiss() } label: {
                                HStack(spacing: 12) {
                                    AvatarCircle(name: p.name, color: p.color, size: 36)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(p.name).font(.system(size: 16)).foregroundStyle(Theme.text)
                                        Text(p.is_admin == true ? "Admin" : "User").font(.caption2).foregroundStyle(Theme.mute)
                                    }
                                    Spacer()
                                    if p.id == app.profile?.id {
                                        Image(systemName: "checkmark").foregroundStyle(Theme.accent)
                                    }
                                }.padding(.vertical, 8).padding(.horizontal).contentShape(Rectangle())
                            }.buttonStyle(.pressable)
                        }
                    }

                    Divider().background(Theme.input).padding(.vertical, 8)
                    AccountAction(icon: "gearshape.fill", label: "Einstellungen") { showSettings = true }
                    if isAdmin {
                        AccountAction(icon: "wrench.and.screwdriver.fill", label: "Konsole (Status & Befehle)") { showConsole = true }
                        AccountAction(icon: "moon.stars.fill", label: "Schlafen-Playlists") { showSleep = true }
                    }
                    AccountAction(icon: "person.2.fill", label: "Profil abmelden") { app.clearProfile(); dismiss() }

                    AccountHeader("APP-VERSION")
                    AppUpdateCard()

                    AccountHeader("SERVER")
                    ForEach(app.savedServers, id: \.self) { s in
                        Button { Task { await app.switchServer(s); dismiss() } } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "server.rack").frame(width: 24).foregroundStyle(Theme.sub)
                                Text(s).font(.system(size: 14)).foregroundStyle(Theme.text).lineLimit(1)
                                Spacer()
                                if s == app.serverURL { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                            }.padding(.vertical, 8).padding(.horizontal).contentShape(Rectangle())
                        }.buttonStyle(.pressable)
                    }
                    AccountAction(icon: "plus.circle", label: "Server hinzufügen / ändern") { app.changeServer(); dismiss() }

                    if isAdmin {
                        Divider().background(Theme.input).padding(.vertical, 8)
                        AccountHeader("ADMIN — PROFILE")
                        ForEach(profiles) { p in
                            let canPromote = p.is_admin != true
                            let canDemote = p.is_admin == true && p.id != app.profile?.id
                            if canPromote || canDemote {
                                Menu {
                                    if canPromote { Button { promote(p, true) } label: { Label("Zum Admin machen", systemImage: "crown") } }
                                    if canDemote { Button(role: .destructive) { promote(p, false) } label: { Label("Admin-Rechte entfernen", systemImage: "crown") } }
                                } label: { adminRow(p, showMenu: true) }
                            } else {
                                adminRow(p, showMenu: false)
                            }
                        }
                    }

                    Text("Discover · \(AppInfo.version)").font(.caption2).foregroundStyle(Theme.mute)
                        .frame(maxWidth: .infinity).padding(.top, 24)
                }.padding(.bottom, 30)
            }
            .scrollContentBackground(.hidden).background(Theme.bg)
            .navigationTitle("Account").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) {
                Button("Fertig") { dismiss() }.foregroundStyle(Theme.accent)
            } }
        }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .sheet(isPresented: $showConsole) { AdminConsoleView() }
        .sheet(isPresented: $showSleep) { SleepConsoleView() }
        .task { profiles = (try? await app.api.profiles()) ?? [] }
    }

    @ViewBuilder private func adminRow(_ p: Profile, showMenu: Bool) -> some View {
        HStack(spacing: 12) {
            AvatarCircle(name: p.name, color: p.color, size: 32)
            Text(p.name).font(.system(size: 15)).foregroundStyle(Theme.text)
            Spacer()
            Text(p.is_admin == true ? "Admin" : "User").font(.caption2)
                .foregroundStyle(p.is_admin == true ? Theme.accent : Theme.mute)
            Image(systemName: p.has_spotify_cookie == true ? "checkmark.seal.fill" : "xmark.seal")
                .font(.caption).foregroundStyle(p.has_spotify_cookie == true ? Theme.accent : Theme.mute)
            if showMenu { Image(systemName: "ellipsis").font(.caption).foregroundStyle(Theme.sub) }
        }.padding(.vertical, 6).padding(.horizontal).contentShape(Rectangle())
    }

    private func promote(_ p: Profile, _ admin: Bool) {
        Task {
            try? await app.api.updateProfile(p.id, fields: ["is_admin": admin])
            profiles = (try? await app.api.profiles()) ?? profiles
        }
    }
}

struct AccountHeader: View {
    let t: String; init(_ t: String) { self.t = t }
    var body: some View {
        Text(t).font(.caption2.bold()).foregroundStyle(Theme.mute)
            .padding(.horizontal).padding(.top, 8)
    }
}

// MARK: - Einstellungen
struct SettingsView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var player: PlayerController
    @Environment(\.dismiss) private var dismiss
    @AppStorage("syncDeviceName") private var syncDeviceName = ""
    @AppStorage(ConnectKeepAlive.minutesKey) private var keepAliveMin = 30
    @State private var name = ""
    @State private var country = ""
    @State private var hideForeign = false
    @State private var color = ""
    @State private var prebuffer = 5

    // Profil-Farbpalette — identisch zur PWA (PROFILE_COLORS).
    private let profileColors: [(hex: String, name: String)] = [
        ("#5b8db8", "Hellblau"), ("#c47a55", "Orange"), ("#b85555", "Rot"), ("#b89e55", "Gelb"),
    ]
    @State private var normalize = false
    @State private var appLogo = AppLogo.current
    @State private var bgKeepalive = false
    @State private var scEnabled = true
    @State private var scSec = 45
    @State private var scPct = 0
    @State private var scPlays = 4
    @State private var cookie = ""
    @State private var cookieMsg = ""
    @State private var loaded = false

    private let bufferOptions: [(Int, String)] = [
        (0, "Aus"), (2, "2 Songs (~10 MB)"), (5, "5 Songs (~25 MB)"),
        (10, "10 Songs (~50 MB)"), (20, "20 Songs (~100 MB)"),
    ]
    private func bufferLabel(_ n: Int) -> String { bufferOptions.first { $0.0 == n }?.1 ?? "\(n) Songs" }
    private let crossfadeOptions: [(Int, String)] = [
        (2, "2 Sekunden"), (4, "4 Sekunden"), (6, "6 Sekunden"),
        (8, "8 Sekunden"), (10, "10 Sekunden"), (12, "12 Sekunden"),
    ]
    // Übergänge (AUFTRAG 6.2), je Profil am Server
    private let uebergangOptions: [(String, String)] = [
        ("aus", "Schnitt (wie bisher)"), ("lueckenlos", "Lückenlos"),
        ("blende", "Weich überblenden"), ("automix", "Automix"),
    ]
    private func uebergangLabel(_ u: String) -> String { uebergangOptions.first { $0.0 == u }?.1 ?? u }
    private func crossfadeLabel(_ n: Int) -> String { crossfadeOptions.first { $0.0 == n }?.1 ?? "\(n) s" }
    private let rateOptions: [(Double, String)] = [
        (1.0, "Normal (1x)"), (1.25, "1.25x"), (1.5, "1.5x"), (1.75, "1.75x"), (2.0, "2x"),
    ]
    private func rateLabel(_ r: Double) -> String { rateOptions.first { $0.0 == r }?.1 ?? "\(r)x" }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    // Profil
                    SettingsGroup("PROFIL") {
                        SettingsField(label: "Name", text: $name) { saveProfile() }
                        SettingsField(label: "Land", text: $country, autoCaps: true) { saveProfile() }
                        Toggle(isOn: $hideForeign) {
                            Text("Fremdsprachige Playlists ausblenden").font(.system(size: 15)).foregroundStyle(Theme.text)
                        }.tint(Theme.accent).onChange(of: hideForeign) { _ in if loaded { saveProfile() } }
                        // Profil-Farbe (wie in der PWA) — faerbt das Account-Avatar
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Farbe").font(.system(size: 15)).foregroundStyle(Theme.text)
                            HStack(spacing: 14) {
                                ForEach(profileColors, id: \.hex) { c in
                                    let selected = color.caseInsensitiveCompare(c.hex) == .orderedSame
                                    Circle()
                                        .fill(LinearGradient(colors: avatarGradient(c.hex),
                                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                                        .frame(width: 36, height: 36)
                                        .overlay(Circle().strokeBorder(.white, lineWidth: selected ? 3 : 0))
                                        .overlay {
                                            if selected {
                                                Image(systemName: "checkmark")
                                                    .font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                                            }
                                        }
                                        .contentShape(Circle())
                                        .onTapGesture {
                                            color = c.hex; Haptics.tap()
                                            if loaded { saveProfile() }
                                        }
                                }
                                Spacer()
                            }
                        }
                    }
                    // Darstellung
                    SettingsGroup("DARSTELLUNG") {
                        Toggle(isOn: $app.liquidGlass) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("iOS 26.5 Design").font(.system(size: 15)).foregroundStyle(Theme.text)
                                Text("Liquid Glass, schwebende Controls und native Aktionsflächen. Ausschalten = klassischer Discover-Look.").font(.caption2).foregroundStyle(Theme.mute)
                            }
                        }.tint(Theme.accent)
                        .onChange(of: app.liquidGlass) { _ in configureAppearance(glass: app.liquidGlass) }
                        // App-Logo: je Profil, dieselbe Auswahl wie in der PWA und im Programm
                        AppLogoPicker(selected: $appLogo) { id in
                            appLogo = id
                            AppLogo.apply(id, erzwingen: true)
                            Task { await app.api.saveSettings(["app_logo": id]) }
                        }
                    }
                    // Sync / Geraete-Name
                    SettingsGroup("GERÄT (SYNC)") {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Geräte-Name").font(.system(size: 15)).foregroundStyle(Theme.text)
                            Text("So erscheint dieses Gerät bei anderen (Fernsteuerung/Senden).")
                                .font(.caption2).foregroundStyle(Theme.mute)
                            TextField(UIDevice.current.name, text: $syncDeviceName)
                                .foregroundStyle(Theme.text).padding(10)
                                .background(Theme.input).clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Nach Pause erreichbar").font(.system(size: 15)).foregroundStyle(Theme.text)
                            Text("So lange lässt sich die Wiedergabe vom PC aufs gesperrte iPhone holen. Kostet etwas Akku.")
                                .font(.caption2).foregroundStyle(Theme.mute)
                            Menu {
                                ForEach([(0, "Aus"), (15, "15 Minuten"), (30, "30 Minuten"), (60, "1 Stunde"), (120, "2 Stunden")], id: \.0) { opt in
                                    Button(opt.1) { keepAliveMin = opt.0 }
                                }
                            } label: {
                                HStack {
                                    Text(keepAliveMin == 0 ? "Aus" : (keepAliveMin >= 60 ? "\(keepAliveMin / 60) \(keepAliveMin == 60 ? "Stunde" : "Stunden")" : "\(keepAliveMin) Minuten"))
                                        .foregroundStyle(Theme.text)
                                    Spacer()
                                    Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(Theme.sub)
                                }.padding(10).background(Theme.input).clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                        }
                    }
                    // Wiedergabe
                    SettingsGroup("WIEDERGABE") {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Offline-Buffer").font(.system(size: 15)).foregroundStyle(Theme.text)
                            Text("Songs vorladen für unterbrochene Verbindung").font(.caption2).foregroundStyle(Theme.mute)
                            Menu {
                                ForEach(bufferOptions, id: \.0) { opt in
                                    Button(opt.1) { prebuffer = opt.0; player.prebufferCount = opt.0; UserDefaults.standard.set(opt.0, forKey: "prebufferCount"); if loaded { saveSettings() } }
                                }
                            } label: {
                                HStack {
                                    Text(bufferLabel(prebuffer)).foregroundStyle(Theme.text)
                                    Spacer()
                                    Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(Theme.sub)
                                }.padding(10).background(Theme.input).clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Übergang zwischen Songs").font(.system(size: 15)).foregroundStyle(Theme.text)
                            Text("Lückenlos lässt die Stille am Ende und Anfang weg, Automix blendet nach Ausklang und Tempo. Gilt auch am PC.")
                                .font(.caption2).foregroundStyle(Theme.mute)
                            Menu {
                                ForEach(uebergangOptions, id: \.0) { opt in
                                    Button(opt.1) {
                                        player.uebergang = opt.0
                                        Task { await app.api.saveSettings(["uebergang": opt.0]) }
                                    }
                                }
                            } label: {
                                HStack {
                                    Text(uebergangLabel(player.uebergang)).foregroundStyle(Theme.text)
                                    Spacer()
                                    Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(Theme.sub)
                                }.padding(10).background(Theme.input).clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                            .accessibilityIdentifier("settings.uebergang")
                            if player.uebergang == "blende" || player.uebergang == "automix" {
                                Text(player.uebergang == "automix" ? "Überblenden, wenn ein Song nicht gemessen ist" : "Überblenden")
                                    .font(.caption2).foregroundStyle(Theme.mute).padding(.top, 4)
                                Menu {
                                    ForEach(crossfadeOptions, id: \.0) { opt in
                                        Button(opt.1) {
                                            player.crossfadeSeconds = opt.0
                                            Task { await app.api.saveSettings(["blende_sek": opt.0]) }
                                        }
                                    }
                                } label: {
                                    HStack {
                                        Text(crossfadeLabel(player.crossfadeSeconds)).foregroundStyle(Theme.text)
                                        Spacer()
                                        Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(Theme.sub)
                                    }.padding(10).background(Theme.input).clipShape(RoundedRectangle(cornerRadius: 8))
                                }
                            }
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Wiedergabe-Tempo").font(.system(size: 15)).foregroundStyle(Theme.text)
                            Text("Geschwindigkeit (Podcasts/Songs) — Tonhöhe bleibt").font(.caption2).foregroundStyle(Theme.mute)
                            Menu {
                                ForEach(rateOptions, id: \.0) { opt in
                                    Button(opt.1) { player.playbackRate = opt.0 }
                                }
                            } label: {
                                HStack {
                                    Text(rateLabel(player.playbackRate)).foregroundStyle(Theme.text)
                                    Spacer()
                                    Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(Theme.sub)
                                }.padding(10).background(Theme.input).clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Equalizer").font(.system(size: 15)).foregroundStyle(Theme.text)
                            Text("Klang-Preset (experimentell)").font(.caption2).foregroundStyle(Theme.mute)
                            Menu {
                                ForEach(Array(EQPreset.all.enumerated()), id: \.offset) { idx, p in
                                    Button(p.name) { player.eqPresetIndex = idx }
                                }
                            } label: {
                                HStack {
                                    Text(EQPreset.all.indices.contains(player.eqPresetIndex) ? EQPreset.all[player.eqPresetIndex].name : "Aus").foregroundStyle(Theme.text)
                                    Spacer()
                                    Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(Theme.sub)
                                }.padding(10).background(Theme.input).clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                        }
                        Toggle(isOn: Binding(get: { player.klangraumAn }, set: { player.klangraumSetzen($0) })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Voller Klang bei leiser Lautstärke").font(.system(size: 15)).foregroundStyle(Theme.text)
                                if !player.klangraumAusgabe.isEmpty {
                                    Text("Für \(player.klangraumAusgabe)").font(.caption2).foregroundStyle(Theme.mute)
                                }
                            }
                        }.tint(Theme.accent).accessibilityIdentifier("settings.klangraum")
                        Toggle(isOn: $normalize) {
                            Text("Lautstärke normalisieren").font(.system(size: 15)).foregroundStyle(Theme.text)
                        }.tint(Theme.accent).onChange(of: normalize) { _ in if loaded { saveSettings() } }
                    }

                    // Auto-Download (Smart-Cache)
                    SettingsGroup("AUTO-DOWNLOAD (SMART-CACHE)") {
                        Toggle(isOn: $scEnabled) {
                            Text("Oft gehörte Songs automatisch auf den Server laden")
                                .font(.system(size: 15)).foregroundStyle(Theme.text)
                        }.tint(Theme.accent).onChange(of: scEnabled) { _ in if loaded { saveSmartCache() } }
                        SCField(label: "...ab so vielen Sekunden gehört (0 = aus)", value: $scSec) { if loaded { saveSmartCache() } }
                        SCField(label: "...ODER ab so viel % der Songlänge (0 = aus)", value: $scPct) { if loaded { saveSmartCache() } }
                        SCField(label: "...ODER nach so vielen Wiedergaben (0 = aus)", value: $scPlays) { if loaded { saveSmartCache() } }
                    }
                    // Spotify-Cookie
                    SettingsGroup("SPOTIFY-COOKIE (sp_dc)") {
                        Text("Cookie-Status: \(app.profile?.has_spotify_cookie == true ? "✓ gesetzt" : "fehlt / abgelaufen")")
                            .font(.system(size: 14)).foregroundStyle(app.profile?.has_spotify_cookie == true ? Theme.accent : Theme.sub)
                        TextField("sp_dc-Wert einfügen", text: $cookie)
                            .autocorrectionDisabled().textInputAutocapitalization(.never)
                            .foregroundStyle(Theme.text).padding(10)
                            .background(Theme.input).clipShape(RoundedRectangle(cornerRadius: 8))
                        Button {
                            guard let id = app.profile?.id, !cookie.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                            Task {
                                let ok = await app.api.setSpotifyCookie(id, sp_dc: cookie.trimmingCharacters(in: .whitespaces))
                                cookieMsg = ok ? "Gespeichert ✓ — Spotify neu verbunden" : "Fehler beim Speichern"
                                if ok { cookie = ""; if let p = try? await app.api.profiles().first(where: { $0.id == id }) { app.profile = p } }
                            }
                        } label: {
                            Text("Cookie speichern").font(.system(size: 15, weight: .semibold)).foregroundStyle(.black)
                                .frame(maxWidth: .infinity).padding(.vertical, 10)
                                .background(Theme.accent).clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                        if !cookieMsg.isEmpty { Text(cookieMsg).font(.caption).foregroundStyle(Theme.sub) }
                        Text("sp_dc holst du im Browser: open.spotify.com → eingeloggt → Entwicklertools → Application → Cookies → sp_dc.")
                            .font(.caption2).foregroundStyle(Theme.mute)
                    }

                    Text("Synchronisiert mit deinem Profil (gleiche Werte wie in der PWA).")
                        .font(.caption2).foregroundStyle(Theme.mute).padding(.horizontal)
                }.padding(.vertical, 16)
            }
            .scrollContentBackground(.hidden).background(Theme.bg)
            .navigationTitle("Einstellungen").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) {
                Button("Fertig") { dismiss() }.foregroundStyle(Theme.accent)
            } }
        }
        .task {
            name = app.profile?.name ?? ""
            country = app.profile?.country ?? "DE"
            hideForeign = app.profile?.hide_foreign_lang_playlists ?? false
            color = app.profile?.color ?? ""
            if let s = try? await app.api.settings() {
                prebuffer = s.prebuffer_count ?? 5; player.prebufferCount = prebuffer; UserDefaults.standard.set(prebuffer, forKey: "prebufferCount")
                normalize = s.normalize_volume ?? false
                if let l = s.app_logo, AppLogo.valid(l) { appLogo = l }
                bgKeepalive = s.bg_keepalive ?? false
                if let sc = s.smart_cache {
                    scEnabled = sc.enabled ?? true
                    scSec = sc.min_listened_sec ?? 45
                    scPct = Int(sc.min_listened_pct ?? 0)
                    scPlays = sc.min_play_count ?? 4
                }
            }
            loaded = true
        }
    }

    private func saveProfile() {
        guard loaded, let id = app.profile?.id else { return }
        var fields: [String: Any] = [
            "name": name, "country": country.uppercased(),
            "hide_foreign_lang_playlists": hideForeign,
        ]
        if !color.isEmpty { fields["color"] = color }
        Task {
            if let p = try? await app.api.updateProfile(id, fields: fields) { app.profile = p }
        }
    }
    private func saveSettings() {
        Task {
            await app.api.saveSettings([
                "prebuffer_count": prebuffer,
                "normalize_volume": normalize,
                "bg_keepalive": bgKeepalive,
            ])
        }
    }
    private func saveSmartCache() {
        Task {
            await app.api.saveSettings(["smart_cache": [
                "enabled": scEnabled,
                "min_listened_sec": scSec,
                "min_listened_pct": scPct,
                "min_play_count": scPlays,
            ]])
        }
    }
}

struct SCField: View {
    let label: String; @Binding var value: Int; let commit: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.system(size: 13)).foregroundStyle(Theme.sub)
            TextField("0", value: $value, format: .number)
                .keyboardType(.numberPad).foregroundStyle(Theme.text).padding(10)
                .background(Theme.input).clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .onChange(of: value) { _ in commit() }
    }
}

struct SettingsGroup<Content: View>: View {
    let title: String; @ViewBuilder let content: Content
    init(_ title: String, @ViewBuilder content: () -> Content) { self.title = title; self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.caption2.bold()).foregroundStyle(Theme.mute)
            content
        }
        .padding(16)
        .background(Theme.elev).clipShape(RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal)
    }
}

struct SettingsField: View {
    let label: String; @Binding var text: String; var autoCaps = false; let commit: () -> Void
    var body: some View {
        HStack {
            Text(label).font(.system(size: 15)).foregroundStyle(Theme.text)
            Spacer()
            TextField("", text: $text)
                .multilineTextAlignment(.trailing).foregroundStyle(Theme.sub)
                .textInputAutocapitalization(autoCaps ? .characters : .words)
                .autocorrectionDisabled()
                .onSubmit(commit)
                .frame(maxWidth: 180)
        }
    }
}

struct AccountAction: View {
    let icon: String; let label: String; let tap: () -> Void
    var body: some View {
        Button(action: tap) {
            HStack(spacing: 14) {
                Image(systemName: icon).frame(width: 24).foregroundStyle(Theme.sub)
                Text(label).font(.system(size: 16)).foregroundStyle(Theme.text)
                Spacer()
            }.padding(.vertical, 10).padding(.horizontal).contentShape(Rectangle())
        }.buttonStyle(.pressable)
    }
}

// MARK: - Suche
struct RecentSearchItem: Codable, Identifiable {
    let uri: String; let name: String; let image: String; let sub: String
    var id: String { uri }
}

struct SearchView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject private var router: TabRouter
    @Namespace private var zoom
    @Environment(\.playerRef) private var playerRef
    private var player: PlayerController { playerRef! }
    @EnvironmentObject var now: NowPlayingState
    @State private var query = ""
    @State private var res: SearchResponse?
    @State private var scope = "all"
    @State private var busy = false
    @State private var searchFailed = false
    @State private var debounce: Task<Void, Never>?
    @AppStorage("recentSearches") private var recentRaw = ""
    @AppStorage("recentSearchItems") private var recentItemsRaw = ""
    @FocusState private var searchFocused: Bool
    @Environment(\.liquidGlass) private var glass
    @State private var selecting = false
    @State private var selected: Set<String> = []
    @State private var showMultiAdd = false
    @State private var ytFassungen: [Track] = []     // Abschnitt „Auf YouTube“ (lädt nach der Suche nach)
    @State private var ytArten: [String] = []
    private var allResultTracks: [Track] { (res?.tracks ?? []) + (res?.local ?? []) }
    private var selectedTracks: [Track] { allResultTracks.filter { selected.contains($0.uri) } }
    private func toggleSel(_ uri: String) {
        if selected.contains(uri) { selected.remove(uri) } else { selected.insert(uri) }
    }

    private var recentItems: [RecentSearchItem] {
        (try? JSONDecoder().decode([RecentSearchItem].self, from: Data(recentItemsRaw.utf8))) ?? []
    }
    private func pushRecentItem(_ it: RecentSearchItem) {
        guard !it.uri.isEmpty, !it.name.isEmpty else { return }
        var list = recentItems.filter { $0.uri != it.uri }
        list.insert(it, at: 0)
        list = Array(list.prefix(12))
        if let d = try? JSONEncoder().encode(list) { recentItemsRaw = String(decoding: d, as: UTF8.self) }
    }
    private func cardSub(_ uri: String) -> String {
        if uri.contains(":album:") { return "Album" }
        if uri.contains(":playlist:") { return "Playlist" }
        if uri.contains(":artist:") { return "Künstler" }
        if uri.contains(":show:") { return "Podcast" }
        return ""
    }

    private let genres: [(String, String, UInt)] = [
        ("Pop", "Pop", 0xDC148C), ("Hip-Hop", "Hip-Hop", 0xBC5900),
        ("Dance / Electronic", "Electronic Dance", 0x1E3264), ("Rock", "Rock", 0xE13300),
        ("Latin", "Latin", 0xE1118C), ("R&B", "R&B", 0x8D67AB),
    ]
    @ViewBuilder private var genreTiles: some View {
        Text("Stöbern").font(.title3.bold()).foregroundStyle(Theme.text)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal).padding(.top, 14)
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            ForEach(genres, id: \.0) { g in
                Button { searchFocused = false; query = g.1; runSearch() } label: {
                    Text(g.0).font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 76, alignment: .topLeading)
                        .padding(14).background(Color(hex6: g.2)).clipShape(RoundedRectangle(cornerRadius: 12))
                }.buttonStyle(.pressable)
            }
        }.padding(.horizontal).padding(.top, 6)
    }
    private var recentList: [String] { recentRaw.split(separator: "\n").map(String.init) }
    private func saveRecent() {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        var list = recentList.filter { $0.lowercased() != q.lowercased() }
        list.insert(q, at: 0)
        recentRaw = list.prefix(10).joined(separator: "\n")
    }
    private func removeRecent(_ q: String) {
        recentRaw = recentList.filter { $0 != q }.joined(separator: "\n")
    }

    var body: some View {
        NavigationStack(path: $router.search) {
            VStack(spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(glass ? Theme.text : .black).font(.system(size: 18, weight: .semibold))
                    TextField("", text: $query, prompt: Text("Songs, Künstler suchen…").foregroundColor(glass ? Theme.sub : Color.black.opacity(0.55)))
                        .foregroundStyle(glass ? Theme.text : .black).tint(glass ? Theme.accent : .black)
                        .textInputAutocapitalization(.never)
                        .submitLabel(.search)
                        .focused($searchFocused)
                        .onSubmit { dismissSearchKeyboard(); runSearch(); saveRecent() }
                        .onChange(of: query) { _ in debounceSearch() }
                    if !query.isEmpty {
                        Button { query = ""; res = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(glass ? Theme.sub : .black.opacity(0.5)) }
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 13)
                .glassSurface(glass, shape: RoundedRectangle(cornerRadius: 10), fallback: .white)
                .padding(.horizontal)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(["all","tracks","playlists","albums","artists","shows","lokal"], id: \.self) { s in
                            Pill(text: label(s), active: scope == s) { dismissSearchKeyboard(); scope = s }
                        }
                    }.padding(.horizontal)
                }

                ScrollView {
                    if let r = res {
                        searchResults(r)
                    } else if busy {
                        SkeletonRows()
                    } else if searchFailed {
                        LoadFailedView(text: "Suche gerade nicht erreichbar") { runSearch() }
                    } else if !recentItems.isEmpty {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            HStack {
                                Text("Letzte Suchanfragen").font(.title3.bold()).foregroundStyle(Theme.text)
                                Spacer()
                                Button("Löschen") { recentItemsRaw = "" }.font(.system(size: 14)).foregroundStyle(Theme.sub)
                            }.padding(.horizontal).padding(.top, 8).padding(.bottom, 4)
                            ForEach(recentItems) { it in
                                Button { searchFocused = false; query = it.name; runSearch() } label: {
                                    HStack(spacing: 12) {
                                        Artwork(url: it.image, size: 48, corner: 4)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(it.name).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                                            if !it.sub.isEmpty {
                                                Text(it.sub).font(.system(size: 13)).foregroundStyle(Theme.sub).lineLimit(1)
                                            }
                                        }
                                        Spacer()
                                        Image(systemName: "arrow.up.backward").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.mute).frame(width: 30, height: 30)
                                    }.padding(.vertical, 6).padding(.horizontal).contentShape(Rectangle())
                                }.buttonStyle(.pressable)
                            }
                            genreTiles
                        }.padding(.top, 6)
                    } else {
                        LazyVStack(alignment: .leading, spacing: 0) { genreTiles }.padding(.top, 4)
                    }
                }
                .scrollContentBackground(.hidden)
                .scrollDismissesKeyboard(.interactively)
                .animation(.easeOut(duration: 0.2), value: res == nil)
                .simultaneousGesture(TapGesture().onEnded { dismissSearchKeyboard() })
                .safeAreaInset(edge: .bottom) { artistStrip }
            }
            .padding(.top, 6)
            .background(Theme.bg)
            .onDisappear { dismissSearchKeyboard() }
            .navigationTitle("Suchen")
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button { searchFocused = false } label: {
                        Image(systemName: "keyboard.chevron.compact.down")
                            .font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.text)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if res != nil {
                        Button { selecting.toggle(); if !selecting { selected = [] }; searchFocused = false } label: {
                            Image(systemName: selecting ? "xmark.circle" : "checklist")
                                .font(.system(size: 17, weight: .semibold)).foregroundStyle(selecting ? Theme.accent : Theme.text)
                        }
                    }
                }
            }
            .overlay(alignment: .bottom) {
                if selecting && !selected.isEmpty {
                    Button { showMultiAdd = true } label: {
                        Label("Zu Playlist hinzufügen (\(selected.count))", systemImage: "plus.circle.fill")
                            .font(.system(size: 16, weight: .semibold)).foregroundStyle(.black)
                            .padding(.horizontal, 22).padding(.vertical, 14)
                            .background(Theme.accent).clipShape(Capsule())
                            .shadow(color: .black.opacity(0.45), radius: 12, y: 4)
                    }.padding(.bottom, 100)
                }
            }
            .sheet(isPresented: $showMultiAdd, onDismiss: { selecting = false; selected = [] }) {
                AddToPlaylistSheet(tracks: selectedTracks).environmentObject(app)
            }
            .trackTargetDestination()
            .navigationDestination(for: Card.self) { c in
                Group {
                    if c.uri.contains(":show:") {
                        PodcastView(uri: c.uri, title: c.name, image: c.image)
                    } else if c.uri.contains(":artist:") {
                        ArtistView(uri: c.uri, name: c.name, image: c.image)
                    } else {
                        TrackListView(uri: c.uri, title: c.name, image: c.image, isAlbum: c.uri.contains(":album:") || c.uri.hasPrefix("navialbum:"))
                    }
                }
                .zoomZiel(c.uri)
                .onAppear {
                    dismissSearchKeyboard()
                    pushRecentItem(RecentSearchItem(uri: c.uri, name: c.name, image: c.image ?? "", sub: cardSub(c.uri)))
                }
            }
        }
        .environment(\.zoomNS, zoom)
    }
    /// Komplette Ergebnis-Liste — ausgelagert, damit die body-ViewBuilder
    /// nicht ueber die Compiler-Komplexitaetsgrenze rutscht.
    @ViewBuilder private func searchResults(_ r: SearchResponse) -> some View {
        LazyVStack(alignment: .leading, spacing: 18) {
            if scope == "all", let hit = r.top_hit, !hit.realURI.isEmpty {
                SectionHeader("Top-Ergebnis")
                TopHitCard(hit: hit)
            }
            if scope == "all" || scope == "tracks", let tracks = r.tracks, !tracks.isEmpty {
                SectionHeader("Songs")
                songRows(tracks, context: "Suche", limit: scope == "tracks" ? 50 : 6)
            }
            if scope == "all" || scope == "tracks", !ytFassungen.isEmpty {
                SectionHeader("Auf YouTube")
                ytRows(ytFassungen, arten: ytArten)
            }
            if scope == "all" || scope == "playlists", let pls = r.playlists, !pls.isEmpty {
                SectionHeader("Playlists"); CardRows(cards: pls, isAlbum: false)
            }
            if scope == "all" || scope == "albums", let als = r.albums, !als.isEmpty {
                SectionHeader("Alben"); CardRows(cards: als, isAlbum: true)
            }
            if scope == "all" || scope == "artists", let ars = r.artists, !ars.isEmpty {
                SectionHeader("Künstler"); CardRows(cards: ars, isAlbum: false)
            }
            if scope == "all" || scope == "shows", let shs = r.shows, !shs.isEmpty {
                SectionHeader("Podcasts"); CardRows(cards: shs, isAlbum: false)
            }
            if scope == "all" || scope == "lokal", let loc = r.local, !loc.isEmpty {
                SectionHeader("Auf dem Server")
                songRows(loc, context: "Server", limit: scope == "lokal" ? 50 : 6)
            }
            if scope == "all" || scope == "lokal", let la = r.local_albums, !la.isEmpty {
                SectionHeader("Alben auf dem Server"); CardRows(cards: la, isAlbum: true)
            }
        }.padding(.bottom, 130).padding(.top, 4)
    }
    @ViewBuilder private func songRows(_ list: [Track], context: String, limit: Int) -> some View {
        ForEach(Array(list.prefix(limit).enumerated()), id: \.offset) { i, t in
            TrackRow(track: t, playing: now.track?.id == t.id,
                     selecting: selecting, selected: selected.contains(t.uri)) {
                tapTrack(t, in: list, at: i, context: context)
            }
        }
    }
    /// Weitere Fassungen von YouTube: Art (Live, Remix, Akustik …) und Länge sichtbar, spielt genau dieses Video.
    @ViewBuilder private func ytRows(_ list: [Track], arten: [String]) -> some View {
        ForEach(Array(list.enumerated()), id: \.offset) { i, t in
            Button { tapTrack(t, in: list, at: i, context: "Suche") } label: {
                HStack(spacing: 12) {
                    Artwork(url: t.image, size: 48, corner: 4)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(t.name).font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(now.track?.id == t.id ? Theme.accent : Theme.text).lineLimit(1)
                        HStack(spacing: 6) {
                            Text((i < arten.count ? arten[i] : "Video").uppercased())
                                .font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.sub)
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Theme.input).clipShape(Capsule())
                            Text(t.artist + (t.durationSec > 0 ? " · " + String(format: "%d:%02d", Int(t.durationSec) / 60, Int(t.durationSec) % 60) : ""))
                                .font(.system(size: 13)).foregroundStyle(Theme.sub).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }.padding(.vertical, 4).padding(.horizontal).contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .contextMenu { TrackMenu(track: t).equatable() }
        }
    }
    /// Tap auf eine Song-Zeile: im Auswahl-Modus toggeln, sonst abspielen.
    /// Ausgelagert, damit die SearchView.body nicht zu komplex zum Typchecken wird.
    private func tapTrack(_ t: Track, in list: [Track], at i: Int, context: String) {
        if selecting { toggleSel(t.uri); return }
        dismissSearchKeyboard()
        pushRecentItem(RecentSearchItem(uri: t.uri, name: t.name, image: t.image ?? "", sub: t.artist))
        if context == "Suche" || context == "Server" {
            player.playFromSearch(t, in: list, at: i, context: context)
        } else {
            player.play(tracks: list, startAt: i, contextName: context, contextURI: "")
        }
    }
    private func dismissSearchKeyboard() {
        searchFocused = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
    private func label(_ s: String) -> String {
        ["all":"Alle","tracks":"Songs","playlists":"Playlists","albums":"Alben","artists":"Künstler","shows":"Podcasts","lokal":"Lokal"][s] ?? s
    }
    /// Kuenstler der laufenden Suche direkt ueber der Tastatur. Die iPhone-Tastatur kennt Namen
    /// wie Colbie Caillat nicht, ein Tipp erspart das Korrigieren.
    @ViewBuilder private var artistStrip: some View {
        let artists = Array((res?.artists ?? []).prefix(6))
        if searchFocused, !query.isEmpty, !artists.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(artists) { a in
                        Button {
                            Haptics.tap()
                            query = a.name
                            dismissSearchKeyboard(); runSearch(); saveRecent()
                        } label: {
                            HStack(spacing: 6) {
                                Artwork(url: a.image, size: 24, corner: 12)
                                Text(a.name).font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(Theme.text).lineLimit(1)
                            }
                            .padding(.leading, 4).padding(.trailing, 12).padding(.vertical, 4)
                            .glassSurface(glass, shape: Capsule(), fallback: Theme.input)
                        }.buttonStyle(.pressable)
                    }
                }.padding(.horizontal).padding(.vertical, 6)
            }
            .padding(.trailing, 60)   // rechts sitzt der Knopf zum Einklappen der Tastatur
            .background(Theme.bg.opacity(0.94))
        }
    }

    private func runSearch() {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        if isPlaylistLink(q) { importPlaylist(q); return }
        if isYouTubeURL(q) { addYTFind(q); return }
        if isSpotifyURL(q) { handleSpotifyLink(q); return }
        busy = true
        ytFassungen = []; ytArten = []
        Task {
            let r = try? await app.api.search(q)
            if let r { res = r }
            searchFailed = r == nil; busy = false
            guard r != nil else { return }
            // „Auf YouTube“ lädt nach, damit die Suche selbst nicht wartet
            let yt = await app.api.searchYouTube(q)
            guard query.trimmingCharacters(in: .whitespaces) == q else { return }
            ytFassungen = yt.tracks; ytArten = yt.arten
        }
    }
    private func isYouTubeURL(_ s: String) -> Bool {
        let l = s.lowercased()
        guard l.contains("youtube.com") || l.contains("youtu.be") else { return false }
        return l.contains("watch?v=") || l.contains("/shorts/") || l.contains("youtu.be/") || l.contains("/embed/")
    }
    /// YouTube-Link als „YouTube-Fund" hinzufuegen, dann nach Interpret+Name suchen.
    private func addYTFind(_ url: String) {
        busy = true
        Task {
            if let t = await app.api.ytAddFind(url: url) {
                query = (t.artist + " " + t.name).trimmingCharacters(in: .whitespaces)   // triggert Suche
            } else {
                busy = false
            }
        }
    }
    private func isSpotifyURL(_ s: String) -> Bool {
        let l = s.lowercased()
        return l.contains("open.spotify.com/") || l.hasPrefix("spotify:")
    }
    /// Spotify-Link aufloesen: Track abspielen, Playlist/Album/Künstler oeffnen.
    private func handleSpotifyLink(_ url: String) {
        busy = true
        Task {
            let r = await app.api.spotifyResolve(url)
            busy = false
            guard let r, r.ok, let type = r.type, let uri = r.uri else { return }
            query = ""
            if type == "track", let name = r.name, !name.isEmpty {
                player.play(tracks: [Track(uri: uri, name: name, artist: r.artist ?? "", image: r.image)],
                            contextName: "Spotify-Link", contextURI: "")
            } else {
                router.search.append(Card(uri: uri, name: r.name ?? "", image: r.image, artist: nil, owner: nil, desc: nil))
            }
        }
    }
    /// Playlist-Link? (Spotify-Playlist oder YouTube/YT-Music-Playlist mit list=)
    private func isPlaylistLink(_ s: String) -> Bool {
        let l = s.lowercased()
        if l.contains("open.spotify.com/") && l.contains("/playlist/") { return true }
        if l.hasPrefix("spotify:playlist:") { return true }
        if (l.contains("youtube.com") || l.contains("youtu.be")) && l.contains("list=") && !l.contains("watch?v=") { return true }
        return false
    }
    /// Playlist-Link importieren: Spotify -> der Bibliothek folgen,
    /// YouTube/YT-Music -> als eigene lokale Playlist. Danach oeffnen + Bibliothek refreshen.
    private func importPlaylist(_ url: String) {
        busy = true
        Task {
            let r = await app.api.importPlaylist(url: url)
            busy = false
            guard let r, r.ok, let uri = r.uri else { return }
            query = ""
            NotificationCenter.default.post(name: .init("discoverPlaylistsChanged"), object: nil)
            router.search.append(Card(uri: uri, name: r.name ?? "", image: nil, artist: nil, owner: nil, desc: nil))
        }
    }
    /// Tippen -> nach kurzer Pause automatisch suchen (wie PWA).
    private func debounceSearch() {
        debounce?.cancel()
        let q = query.trimmingCharacters(in: .whitespaces)
        if q.isEmpty { res = nil; busy = false; searchFailed = false; return }
        if isPlaylistLink(q) { return }   // Import nur bei explizitem Absenden (Enter)
        if isYouTubeURL(q) { addYTFind(q); return }
        if isSpotifyURL(q) { handleSpotifyLink(q); return }
        debounce = Task {
            try? await Task.sleep(nanoseconds: 350_000_000)
            if Task.isCancelled { return }
            busy = true
            let r = try? await app.api.search(q)
            if Task.isCancelled { return }
            if let r { res = r }
            searchFailed = r == nil; busy = false
            // Tippen beendet: oberste Treffer vorbereiten, der erste Start kostet sonst ~4 s
            try? await Task.sleep(nanoseconds: 700_000_000)
            if Task.isCancelled { return }
            if let t = r?.tracks, !t.isEmpty { await app.api.prewarmPlaylist(Array(t.prefix(3))) }
        }
    }
}

struct TopHitCard: View {
    @Environment(\.playerRef) private var playerRef
    private var player: PlayerController { playerRef! }
    @EnvironmentObject var now: NowPlayingState
    let hit: TopHit
    var body: some View {
        Group {
            if hit.type == "track" {
                Button {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    let t = Track(uri: hit.realURI, name: hit.name ?? "", artist: hit.artist ?? "", image: hit.image)
                    player.playFromSearch(t, in: [t], at: 0, context: "")
                } label: { card }.buttonStyle(.pressable)
            } else {
                NavigationLink(value: Card(uri: hit.realURI, name: hit.name ?? "", image: hit.image, artist: hit.artist, owner: nil, desc: nil)) {
                    card.zoomQuelle(hit.realURI)
                }.buttonStyle(.pressable)
            }
        }
    }
    private var card: some View {
        HStack(spacing: 14) {
            Artwork(url: hit.image, size: 92, corner: hit.type == "artist" ? 46 : 8)
            VStack(alignment: .leading, spacing: 6) {
                Text(hit.name ?? "").font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.text).lineLimit(2)
                Text(hit.typeLabel).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.sub)
            }
            Spacer(minLength: 0)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.elev).clipShape(RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal)
    }
}

struct CardRows: View {
    let cards: [Card]; let isAlbum: Bool
    var body: some View {
        ForEach(cards) { c in
            NavigationLink(value: c) {
                HStack(spacing: 12) {
                    Artwork(url: c.image, size: 50, corner: isAlbum || c.uri.contains(":artist:") ? 25 : 4)
                        .zoomQuelle(c.uri)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(c.name).font(.system(size: 15)).foregroundStyle(Theme.text).lineLimit(1)
                        Text(c.artist ?? c.owner ?? "").font(.caption).foregroundStyle(Theme.sub).lineLimit(1)
                    }
                    Spacer()
                }.padding(.horizontal).contentShape(Rectangle())
            }.buttonStyle(.pressable)
        }
    }
}

// MARK: - Künstler/Album-Navigation aus dem Track-Menue (Modal-Sheets)
/// Künstler oder Album eines Songs. Lokale, YouTube- und Radio-Songs kennen oft keine
/// Spotify-Verweise, dann wird der passende Eintrag über Titel und Künstler gesucht.
private struct TrackTargetView: View {
    enum Kind { case artist, album }
    let track: Track
    let kind: Kind
    @State private var uri: String?
    @State private var failed = false
    private var title: String {
        kind == .artist ? (track.artists?.first?.name ?? track.artist) : (track.album ?? "Album")
    }
    var body: some View {
        Group {
            if let uri {
                if kind == .artist {
                    ArtistView(uri: uri, name: title, image: track.image)
                } else {
                    TrackListView(uri: uri, title: title, image: track.image, isAlbum: true)
                }
            } else if failed {
                ContentUnavailableView("Nichts gefunden", systemImage: "magnifyingglass", description: Text(title))
            } else {
                LoadingView()
            }
        }
        .task {
            guard uri == nil, let api = DiscoverServices.app?.api else { return }
            let found = kind == .artist ? await api.artistURI(of: track) : await api.albumURI(of: track)
            withAnimation(Motion.quick) {
                uri = found
                failed = found == nil
            }
        }
    }
}

/// Dasselbe Menü für Zeilen, die keine eigene Menü-Logik brauchen.
private struct TrackContextMenu: ViewModifier {
    let track: Track
    @State private var showArtist = false
    @State private var showAlbum = false
    @State private var showAddPlaylist = false
    @State private var showSendUser = false
    @State private var showFixYT = false
    func body(content: Content) -> some View {
        content
            .contextMenu {
                TrackMenu(track: track, onShowArtist: { showArtist = true }, onShowAlbum: { showAlbum = true },
                          onAddToPlaylist: { showAddPlaylist = true }, onSendToUser: { showSendUser = true },
                          onFixYTMatch: { showFixYT = true }).equatable()
            }
            .trackNavSheets(track: track, showArtist: $showArtist, showAlbum: $showAlbum, showAddPlaylist: $showAddPlaylist,
                            showSendUser: $showSendUser, showFixYT: $showFixYT)
    }
}

private struct TrackNavSheets: ViewModifier {
    let track: Track
    @Binding var showArtist: Bool
    @Binding var showAlbum: Bool
    @Binding var showAddPlaylist: Bool
    @Binding var showSendUser: Bool
    @Binding var showFixYT: Bool
    @Environment(\.tabRouter) private var router
    func body(content: Content) -> some View {
        content
            // In den Tabs öffnet „Gehe zu“ eine echte Seite im Stapel, sonst ein Blatt
            .sheet(isPresented: router == nil ? $showArtist : .constant(false)) {
                NavigationStack { TrackTargetView(track: track, kind: .artist) }
                    .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: router == nil ? $showAlbum : .constant(false)) {
                NavigationStack { TrackTargetView(track: track, kind: .album) }
                    .presentationDragIndicator(.visible)
            }
            .onChange(of: showArtist) { _, on in
                guard on, let router else { return }
                showArtist = false
                router.open(TrackTarget(track: track, artist: true))
            }
            .onChange(of: showAlbum) { _, on in
                guard on, let router else { return }
                showAlbum = false
                router.open(TrackTarget(track: track, artist: false))
            }
            .sheet(isPresented: $showAddPlaylist) { AddToPlaylistSheet(track: track) }
            .sheet(isPresented: $showSendUser) { SendToUserSheet(track: track) }
            .sheet(isPresented: $showFixYT) { YTMatchSheet(track: track) }
    }
}
extension View {
    func trackContextMenu(_ track: Track) -> some View { modifier(TrackContextMenu(track: track)) }
    func trackNavSheets(track: Track, showArtist: Binding<Bool>, showAlbum: Binding<Bool>, showAddPlaylist: Binding<Bool>, showSendUser: Binding<Bool>, showFixYT: Binding<Bool>) -> some View {
        modifier(TrackNavSheets(track: track, showArtist: showArtist, showAlbum: showAlbum, showAddPlaylist: showAddPlaylist, showSendUser: showSendUser, showFixYT: showFixYT))
    }
}

// MARK: - "An Nutzer senden" — Profil-Auswahl (cross-user queue_inject, erreicht auch PWA)
struct SendToUserSheet: View {
    let track: Track
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var profiles: [Profile] = []
    @State private var status = ""
    @State private var sendingTo: String?
    private var mergedProfiles: [Profile] {
        var seen = Set<String>()
        return (profiles + app.allProfiles).filter { p in
            guard p.id != app.profile?.id, !seen.contains(p.id) else { return false }
            seen.insert(p.id)
            return true
        }
    }
    private var others: [Profile] { mergedProfiles }
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Artwork(url: track.image, size: 44, corner: 4)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.name).font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.text).lineLimit(1)
                        Text(track.artist).font(.system(size: 13)).foregroundStyle(Theme.sub).lineLimit(1)
                    }
                    Spacer()
                }.padding()
                if others.isEmpty {
                    Text("Keine anderen Profile gefunden.").font(.system(size: 14)).foregroundStyle(Theme.mute).padding(.top, 40)
                }
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(others) { p in
                            Button { send(p) } label: {
                                HStack(spacing: 12) {
                                    AvatarCircle(name: p.name, color: p.color, size: 40)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(p.name).font(.system(size: 16)).foregroundStyle(Theme.text)
                                        Text("Als Nächstes oder in die Inbox")
                                            .font(.caption).foregroundStyle(Theme.sub)
                                    }
                                    Spacer()
                                    if sendingTo == p.id {
                                        ProgressView().controlSize(.small).tint(Theme.sub)
                                    } else {
                                        Image(systemName: "paperplane").foregroundStyle(Theme.sub)
                                    }
                                }.padding(.horizontal).padding(.vertical, 8).contentShape(Rectangle())
                            }.buttonStyle(.pressable).disabled(sendingTo != nil)
                        }
                    }.padding(.top, 4)
                }
                Spacer()
            }
            .background(Theme.bg)
            .navigationTitle("An Nutzer senden").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Abbrechen") { dismiss() }.foregroundStyle(Theme.accent) } }
            .overlay(alignment: .bottom) {
                if !status.isEmpty {
                    Text(status).font(.system(size: 14, weight: .semibold)).foregroundStyle(.black)
                        .padding(.horizontal, 18).padding(.vertical, 10)
                        .background(Theme.accent).clipShape(Capsule()).padding(.bottom, 30)
                }
            }
        }
        .onAppear { profiles = app.allProfiles }
        .task {
            if let fresh = try? await app.api.profiles(), !fresh.isEmpty {
                profiles = fresh
                app.allProfiles = fresh
            }
        }
    }
    private func send(_ p: Profile) {
        guard sendingTo == nil else { return }
        sendingTo = p.id
        Task {
            let ok = await app.api.pushToProfile(p.id, track: track)
            status = ok ? "An \(p.name) gesendet" : "Senden fehlgeschlagen"
            sendingTo = nil
            Haptics.tap(ok ? .medium : .light)
            try? await Task.sleep(nanoseconds: 900_000_000)
            if ok { dismiss() } else { status = "" }
        }
    }
}

// MARK: - "Zu Playlist hinzufügen" — Auswahl-Sheet (1 oder mehrere Songs)
struct AddToPlaylistSheet: View {
    let tracks: [Track]
    init(track: Track) { self.tracks = [track] }
    init(tracks: [Track]) { self.tracks = tracks }
    private var first: Track { tracks.first ?? Track(uri: "", name: "", artist: "", image: nil) }
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var filter = ""
    @State private var newName = ""
    @State private var showNew = false
    @State private var status = ""
    private var shown: [Playlist] {
        let base = app.playlists.filter { $0.uri.hasPrefix("spotify:playlist:") }
        let filtered = filter.isEmpty ? base : base.filter { $0.name.localizedCaseInsensitiveContains(filter) }
        // Aktuell laufende Playlist ganz nach oben.
        let cur = app.player.ctxURI
        if !cur.isEmpty, let i = filtered.firstIndex(where: { $0.uri == cur }), i > 0 {
            var r = filtered
            r.insert(r.remove(at: i), at: 0)
            return r
        }
        return filtered
    }
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Artwork(url: first.image, size: 44, corner: 4)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tracks.count > 1 ? "\(tracks.count) Songs" : first.name)
                            .font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.text).lineLimit(1)
                        Text(tracks.count > 1 ? "zu einer Playlist hinzufügen" : first.artist)
                            .font(.system(size: 13)).foregroundStyle(Theme.sub).lineLimit(1)
                    }
                    Spacer()
                }.padding()
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.mute)
                    TextField("Playlist suchen…", text: $filter).foregroundStyle(Theme.text)
                }.padding(10).background(Theme.input).clipShape(RoundedRectangle(cornerRadius: 8)).padding(.horizontal)
                Button { newName = ""; showNew = true } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "plus").font(.system(size: 18, weight: .semibold))
                            .frame(width: 44, height: 44).background(Theme.input)
                            .clipShape(RoundedRectangle(cornerRadius: 6)).foregroundStyle(Theme.text)
                        Text("Neue Playlist").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.text)
                        Spacer()
                    }.padding(.horizontal).padding(.vertical, 8).contentShape(Rectangle())
                }.buttonStyle(.pressable)
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(shown) { pl in
                            Button { Task { await doAdd(pl.uri, pl.name) } } label: {
                                HStack(spacing: 12) {
                                    Artwork(url: pl.image, size: 44, corner: 4)
                                    Text(pl.name).font(.system(size: 16)).foregroundStyle(Theme.text).lineLimit(1)
                                    if pl.uri == app.player.ctxURI {
                                        Text("· läuft").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.accent)
                                    }
                                    Spacer()
                                }.padding(.horizontal).padding(.vertical, 6).contentShape(Rectangle())
                            }.buttonStyle(.pressable)
                        }
                    }.padding(.top, 4)
                }
            }
            .background(Theme.bg)
            .navigationTitle("Zu Playlist hinzufügen").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Abbrechen") { dismiss() }.foregroundStyle(Theme.accent) } }
            .alert("Neue Playlist", isPresented: $showNew) {
                TextField("Name", text: $newName)
                Button("Erstellen") { createAndAdd() }
                Button("Abbrechen", role: .cancel) {}
            }
            .overlay(alignment: .bottom) {
                if !status.isEmpty {
                    Text(status).font(.system(size: 14, weight: .semibold)).foregroundStyle(.black)
                        .padding(.horizontal, 18).padding(.vertical, 10)
                        .background(Theme.accent).clipShape(Capsule()).padding(.bottom, 30)
                }
            }
        }
        .task { await app.loadPlaylists() }
    }
    private func doAdd(_ uri: String, _ name: String) async {
        let ok: Bool
        if tracks.count == 1 {
            ok = await app.api.addTrack(playlistURI: uri, track: first, playlistName: name)
        } else {
            ok = await app.api.addTracks(playlistURI: uri, tracks: tracks) > 0
        }
        status = ok ? (tracks.count > 1 ? "\(tracks.count) hinzugefügt ✓" : "Hinzugefügt ✓") : "Fehler – erneut versuchen"
        Haptics.tap()
        try? await Task.sleep(nanoseconds: 800_000_000)
        if ok { dismiss() } else { status = "" }
    }
    private func createAndAdd() {
        let n = newName.trimmingCharacters(in: .whitespaces); guard !n.isEmpty else { return }
        Task {
            guard let uri = await app.api.createPlaylist(name: n) else { status = "Fehler beim Erstellen"; return }
            await doAdd(uri, n)
            await app.loadPlaylists()
            NotificationCenter.default.post(name: .init("discoverPlaylistsChanged"), object: nil)
        }
    }
}

// MARK: - Bibliothek
struct LibraryView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject private var router: TabRouter
    @Namespace private var zoom
    @Environment(\.playerRef) private var playerRef
    private var player: PlayerController { playerRef! }
    @EnvironmentObject var now: NowPlayingState
    @EnvironmentObject var downloads: DownloadManager
    @Environment(\.liquidGlass) private var glass
    @State private var playlists: [Playlist] = []
    @State private var subs: Set<String> = []
    @State private var subSync: [String: String] = [:]
    @State private var history: [HistoryEntry] = []
    @State private var filter = ""
    @State private var tab = "all"

    private func isRadioItem(_ uri: String) -> Bool {
        uri.hasPrefix("radio-name:") || uri.hasPrefix("radio:") || uri.hasPrefix("radio-id:")
    }
    private func isLiked(_ uri: String) -> Bool { uri.contains("collection:tracks") }
    private var radioPlaylists: [Playlist] {
        var list = playlists.filter { isRadioItem($0.uri) }
        if !filter.isEmpty { list = list.filter { $0.name.localizedCaseInsensitiveContains(filter) } }
        return list
    }

    @State private var loaded = false
    private let tabs: [(String, String)] = [
        ("all", "Alle"), ("subs", "Abos"), ("alpha", "A–Z"),
        ("radios", "Radios"), ("history", "Verlauf"), ("offline", "Offline"),
    ]

    private var shown: [Playlist] {
        var list = playlists.filter { !isRadioItem($0.uri) && !isLiked($0.uri) }   // Radios raus, Liked Songs extra
        // Liked Songs steht seit 08.11.2026 wieder ganz oben: Das Herz im Player legt Songs dort ab.
        var liked: [Playlist] = tab == "subs" ? [] : playlists.filter { isLiked($0.uri) }
        if tab == "subs" { list = list.filter { subs.contains($0.uri) } }
        if !filter.isEmpty {
            list = list.filter { $0.name.localizedCaseInsensitiveContains(filter) }
            liked = liked.filter { $0.name.localizedCaseInsensitiveContains(filter) }
        }
        if tab == "alpha" { list.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending } }
        // Abo-Playlists immer oben
        return liked + list.filter { subs.contains($0.uri) } + list.filter { !subs.contains($0.uri) }
    }

    var body: some View {
        NavigationStack(path: $router.library) {
            ScrollView {
                Text("Meine Bibliothek").font(.system(size: 28, weight: .heavy)).foregroundStyle(Theme.text)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal).padding(.top, 6)

                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.mute)
                    TextField("In Bibliothek suchen", text: $filter).foregroundStyle(Theme.text)
                }.padding(.horizontal, 14).padding(.vertical, 12)
                    .glassSurface(glass, shape: RoundedRectangle(cornerRadius: 8), fallback: Theme.input)
                    .padding(.horizontal).padding(.top, 10)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(tabs, id: \.0) { f in
                            Pill(text: f.1, active: tab == f.0, activeBg: Theme.accent) { tab = f.0 }
                        }
                    }.padding(.horizontal)
                }.padding(.top, 10)

                LazyVStack(spacing: 2) {
                    if tab == "radios" {
                        ForEach(radioPlaylists) { pl in
                            NavigationLink(value: pl) {
                                LibraryRow(pl: pl, subscribed: false, sync: nil)
                            }.buttonStyle(.pressable)
                            .contextMenu { PlaylistMenu(uri: pl.uri, name: pl.name, onDeleted: { Task { await load() } }).equatable() }
                        }
                    } else if tab == "offline" {
                        if downloads.tracks.isEmpty {
                            Text("Noch nichts heruntergeladen.\nIm Song-Menü (…) auf Herunterladen tippen.")
                                .font(.system(size: 14)).foregroundStyle(Theme.mute)
                                .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.top, 50)
                        }
                        // Downloads nach Quelle gruppiert: Playlists/Podcasts als Ordner,
                        // einzeln geladene Songs flach darunter.
                        ForEach(downloads.groups) { g in
                            if let c = g.collection {
                                NavigationLink(value: c) {
                                    OfflineFolderRow(collection: c, count: g.tracks.count, cover: g.tracks.first?.image)
                                }.buttonStyle(.pressable)
                            } else {
                                ForEach(Array(g.tracks.enumerated()), id: \.offset) { i, t in
                                    TrackRow(track: t, playing: now.track?.id == t.id) {
                                        player.play(tracks: g.tracks, startAt: i, contextName: "Offline", contextURI: "")
                                    }
                                }
                            }
                        }
                    } else if tab == "history" {
                        ForEach(history) { e in
                            if (e.kind ?? "") == "track" {
                                Button {
                                    player.play(tracks: [Track(uri: e.uri, name: e.name, artist: e.artist ?? "", image: e.image)],
                                                contextName: e.context_name ?? "", contextURI: e.context_uri ?? "")
                                } label: { HistoryEntryRow(entry: e) }.buttonStyle(.pressable)
                                .trackContextMenu(Track(uri: e.uri, name: e.name, artist: e.artist ?? "", image: e.image))
                            } else {
                                NavigationLink(value: HomeItem(uri: e.uri, name: e.name, image: e.image, sub: e.context_name, type: e.kind)) {
                                    HistoryEntryRow(entry: e)
                                }.buttonStyle(.pressable)
                            }
                        }
                    } else {
                        ForEach(shown) { pl in
                            NavigationLink(value: pl) {
                                LibraryRow(pl: pl, subscribed: subs.contains(pl.uri), sync: subSync[pl.uri])
                            }.buttonStyle(.pressable)
                            .contextMenu { PlaylistMenu(uri: pl.uri, name: pl.name).equatable() }
                        }
                    }
                }.padding(.top, 10).padding(.bottom, 130)
                .animation(Motion.quick, value: tab)
            }
            .scrollContentBackground(.hidden).background(Theme.bg)
            .overlay { if !loaded && playlists.isEmpty && tab != "offline" { SkeletonRows() } }   // Offline-Tab nie blockieren
            .animation(.easeOut(duration: 0.25), value: loaded)
            .navigationTitle("").navigationBarTitleDisplayMode(.inline)
            .trackTargetDestination()
            .navigationDestination(for: Playlist.self) { pl in
                TrackListView(uri: pl.uri, title: pl.name, image: pl.image, isAlbum: false)
                    .zoomZiel(pl.uri)
            }
            .navigationDestination(for: OfflineCollection.self) { c in
                OfflineCollectionView(collection: c)
            }
            .navigationDestination(for: HomeItem.self) { it in
                Group {
                    if (it.type ?? "") == "show" || it.uri.contains(":show:") {
                        PodcastView(uri: it.uri, title: it.name, image: it.image)
                    } else if (it.type ?? "") == "artist" || it.uri.contains(":artist:") {
                        ArtistView(uri: it.uri, name: it.name, image: it.image)
                    } else {
                        TrackListView(uri: it.uri, title: it.name, image: it.image, isAlbum: it.type == "album")
                    }
                }.zoomZiel(it.uri)
            }
            .refreshable { await load() }
        }
        .environment(\.zoomNS, zoom)
        .refreshable { await load() }
        .task(id: app.profile?.id) { await load() }
        .task(id: tab) {
            if tab == "history" { history = (try? await app.api.history()) ?? [] }
        }
        .onReceive(NotificationCenter.default.publisher(for: .init("discoverPlaylistsChanged"))) { _ in
            Task { await load() }
        }
    }
    private func load() async {
        // Cache sofort (Playlists + Abos) -> Sortierung gleich korrekt, kein Hochschnellen
        if playlists.isEmpty { playlists = app.cacheGet("playlists", [Playlist].self) ?? [] }
        if subs.isEmpty, let cs = app.cacheGet("subs", [SubItem].self) { applySubs(cs) }
        // ALLE Seiten paginiert nachladen (wie PWA): Seite 1 zeigt sofort, der
        // Rest fuellt sich inkrementell — sonst brach die Liste nach ~50 ab.
        // Song-Radios liegen an einem eigenen Endpoint -> sonst fehlen sie in der Bibliothek
        let radios = await app.api.radioPlaylists()
        // Bis alle Seiten da sind, bleibt der Rest aus dem Zwischenspeicher stehen: bei 557 Playlists
        // schrumpfte die Liste sonst beim Nachladen auf 50 und wuchs Seite für Seite wieder (AUFTRAG 7.8).
        let vorher = playlists.filter { !isRadioItem($0.uri) }
        var all: [Playlist] = []
        var seen = Set<String>()
        var offset = 0
        var gotAny = false
        var komplett = false
        for _ in 0..<40 {
            guard let page = try? await app.api.playlistsPage(offset: offset) else { break }
            gotAny = true
            all.append(contentsOf: page.items)
            page.items.forEach { seen.insert($0.uri) }
            if !(page.has_more ?? false) || page.items.isEmpty { komplett = true; break }
            playlists = radios + all + vorher.filter { !seen.contains($0.uri) }   // Radios immer mit anzeigen
            offset = page.next_offset ?? (offset + page.items.count)
        }
        if komplett {
            playlists = radios + all
            app.cacheSet("playlists", all)   // Cache nur die echten Playlists (Radios laufen ab)
            indexPlaylistsInSpotlight(all)   // iOS-Suche
        } else if gotAny {
            playlists = radios + all + vorher.filter { !seen.contains($0.uri) }   // abgebrochen: Rest aus dem Zwischenspeicher
        } else if !radios.isEmpty {
            playlists = radios + playlists.filter { !isRadioItem($0.uri) }   // Fetch fehlgeschlagen -> wenigstens Radios
        }
        if let s = try? await app.api.subscriptions() { applySubs(s); app.cacheSet("subs", s) }
        loaded = true
    }
    private func applySubs(_ s: [SubItem]) {
        subs = Set(s.map { $0.uri })
        subSync = Dictionary(s.compactMap { i in i.last_sync.map { (i.uri, $0) } }) { a, _ in a }
    }
}

struct LibraryRow: View {
    let pl: Playlist; let subscribed: Bool; let sync: String?
    var body: some View {
        HStack(spacing: 12) {
            ZStack(alignment: .bottomLeading) {
                Artwork(url: pl.image, size: 56, corner: 4)
                    .zoomQuelle(pl.uri)
                if subscribed {
                    Image(systemName: "bell.fill").font(.system(size: 10)).foregroundStyle(.black)
                        .padding(5).background(Circle().fill(Theme.accent)).offset(x: -3, y: 3)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    if subscribed {
                        Image(systemName: "pin.fill").font(.system(size: 11)).foregroundStyle(Theme.accent)
                    }
                    Text(pl.name).font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
                }
                HStack(spacing: 4) {
                    Text(subscribed ? "Abo" : "Playlist").font(.system(size: 13))
                        .foregroundStyle(subscribed ? Theme.accent : Theme.sub)
                    if let s = sync { Text("· sync \(s)").font(.system(size: 13)).foregroundStyle(Theme.sub) }
                }
            }
            Spacer(minLength: 0)
        }.padding(.vertical, 8).padding(.horizontal).contentShape(Rectangle())
    }
}

struct HistoryRow: View {
    let item: HomeItem
    var body: some View {
        HStack(spacing: 12) {
            Artwork(url: item.image, size: 56, corner: (item.type ?? "") == "artist" ? 28 : 6)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                Text(item.sub ?? (item.type ?? "").capitalized).font(.system(size: 13)).foregroundStyle(Theme.sub).lineLimit(1)
            }
            Spacer(minLength: 0)
        }.padding(.vertical, 6).padding(.horizontal).contentShape(Rectangle())
    }
}

struct HistoryEntryRow: View {
    let entry: HistoryEntry
    private var isTrack: Bool { (entry.kind ?? "") == "track" }
    var body: some View {
        HStack(spacing: 12) {
            Artwork(url: entry.image, size: 50, corner: isTrack ? 4 : 6)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.name).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                Text((entry.artist?.isEmpty == false ? entry.artist! : (entry.context_name ?? "")))
                    .font(.system(size: 13)).foregroundStyle(Theme.sub).lineLimit(1)
            }
            Spacer(minLength: 0)
        }.padding(.vertical, 6).padding(.horizontal).contentShape(Rectangle())
    }
}

struct RadioRow: View {
    let station: RadioStation
    var body: some View {
        HStack(spacing: 12) {
            Artwork(url: station.favicon, size: 50, corner: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(station.name).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                Text(station.country ?? "Live-Radio").font(.system(size: 13)).foregroundStyle(Theme.sub)
            }
            Spacer()
            Image(systemName: "star.fill").foregroundStyle(Theme.accent)
        }.padding(.vertical, 7).padding(.horizontal).contentShape(Rectangle())
    }
}

// MARK: - Radio
struct RadioView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject private var router: TabRouter
    @Environment(\.playerRef) private var playerRef
    private var player: PlayerController { playerRef! }
    @EnvironmentObject var now: NowPlayingState
    @State private var stations: [RadioStation] = []
    @State private var loaded = false
    @State private var showSearch = false

    var body: some View {
        NavigationStack(path: $router.radio) {
            ScrollView {
                Text("Live-Radio").font(.system(size: 28, weight: .heavy)).foregroundStyle(Theme.text)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal).padding(.top, 6)
                LazyVStack(spacing: 4) {
                    ForEach(stations) { st in
                        Button { player.playRadio(st) } label: { RadioRow(station: st) }.buttonStyle(.pressable)
                    }
                }.padding(.top, 10).padding(.bottom, 130)
                if loaded && stations.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "antenna.radiowaves.left.and.right").font(.system(size: 34)).foregroundStyle(Theme.sub)
                        Text("Noch keine Sender. Tippe auf + um welche hinzuzufügen.")
                            .font(.system(size: 14)).foregroundStyle(Theme.sub).multilineTextAlignment(.center)
                    }.frame(maxWidth: .infinity).padding(.top, 60).padding(.horizontal, 30)
                }
            }
            .scrollContentBackground(.hidden).background(Theme.bg)
            .navigationTitle("").navigationBarTitleDisplayMode(.inline)
            .trackTargetDestination()
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSearch = true } label: {
                        Image(systemName: "plus").font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.text)
                    }
                }
            }
            .overlay { if !loaded { LoadingView() } }
            .animation(.easeOut(duration: 0.25), value: loaded)
        }
        .sheet(isPresented: $showSearch) { RadioSearchSheet(onAdded: { await reload() }).environmentObject(app) }
        .task { if !loaded { await reload() } }
    }
    private func reload() async {
        stations = (try? await app.api.radioFavorites()) ?? []
        loaded = true
    }
}

// MARK: - Radiosender suchen + hinzufuegen
struct RadioSearchSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.liquidGlass) private var glass
    var onAdded: () async -> Void
    @State private var query = ""
    @State private var results: [RadioStation] = []
    @State private var searching = false
    @State private var added: Set<String> = []

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.sub)
                    TextField("Sender suchen (z.B. SWR3, 1Live)", text: $query)
                        .textInputAutocapitalization(.never)
                        .foregroundStyle(Theme.text)
                        .onSubmit { Task { await run() } }
                    if !query.isEmpty {
                        Button { query = ""; results = [] } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.sub) }
                    }
                }
                .padding(10).glassSurface(glass, shape: RoundedRectangle(cornerRadius: 10), fallback: Theme.input).padding()
                List {
                    if searching {
                        HStack { Spacer(); ProgressView().tint(Theme.accent); Spacer() }.listRowBackground(Color.clear)
                    }
                    ForEach(results) { st in
                        HStack(spacing: 12) {
                            Artwork(url: st.favicon, size: 40, corner: 6)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(st.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                                if let c = st.country, !c.isEmpty {
                                    Text(c).font(.system(size: 12)).foregroundStyle(Theme.sub)
                                }
                            }
                            Spacer()
                            Button {
                                Task {
                                    if await app.api.addRadioFavorite(st) {
                                        added.insert(st.id); Haptics.tap(); await onAdded()
                                    }
                                }
                            } label: {
                                Image(systemName: added.contains(st.id) ? "checkmark.circle.fill" : "plus.circle")
                                    .font(.system(size: 24)).foregroundStyle(added.contains(st.id) ? Theme.accent : Theme.text)
                            }.buttonStyle(.pressable).disabled(added.contains(st.id))
                        }.listRowBackground(Color.clear)
                    }
                }
                .listStyle(.plain).scrollContentBackground(.hidden)
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("Sender hinzufügen").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Fertig") { dismiss() } } }
        }
    }
    private func run() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        searching = true
        results = await app.api.radioSearch(q)
        searching = false
    }
}

// MARK: - Artist-Seite
// MARK: - Track-Liste (Playlist/Album-Detail)
struct TrackListView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.playerRef) private var playerRef
    private var player: PlayerController { playerRef! }
    @EnvironmentObject var now: NowPlayingState
    @EnvironmentObject var downloads: DownloadManager
    @Environment(\.liquidGlass) private var glass
    @Environment(\.dismiss) private var dismiss
    let uri: String; let title: String; let image: String?; let isAlbum: Bool
    @State private var tracks: [Track] = []
    @State private var recs: [Track] = []
    @AppStorage("recsUnbekannt") private var recsUnbekannt = false   // „Nur Unbekanntes“ (AUFTRAG 5.3)
    @State private var unbLaedt = false
    @State private var loading = true
    @State private var hero: Color = Theme.elev
    @State private var reload = 0
    @State private var loadedReload: Int?
    @State private var recsReload: Int?
    @State private var loadFailed = false
    @State private var moreLoading = false
    @State private var isSubscribed = false
    @State private var addedRecs: Set<String> = []
    @State private var copyMsg = ""
    @State private var showDeleteConfirm = false
    @State private var selecting = false
    @State private var selected: Set<String> = []
    @State private var showMultiAdd = false
    @State private var showYouTubeShare = false
    @State private var albumInfo: PlaylistTracksResponse?
    @State private var anhang: PlaylistAnhang?
    @State private var zuo: ZuordnungStand?
    @State private var showZuo = false
    @State private var zuoRunde = 0          // nach „Match von Hand fixen“ neu zählen
    private var selectedTracks: [Track] { (tracks + recs).filter { selected.contains($0.uri) } }
    private func toggleSel(_ uri: String) {
        if selected.contains(uri) { selected.remove(uri) } else { selected.insert(uri) }
    }

    private func copyAsOwn() {
        guard !tracks.isEmpty else { return }
        copyMsg = "Kopiere \(tracks.count) Songs…"
        Task {
            let res = await app.api.copyPlaylist(sourceURI: uri, name: title + " (Kopie)")
            copyMsg = res != nil ? "Kopiert ✓ (\(res!.count) Songs)" : "Fehler beim Kopieren"
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            copyMsg = ""
        }
    }

    private func deletePlaylist() {
        Task {
            let ok = await app.api.deletePlaylist(uri: uri)
            await MainActor.run {
                if ok {
                    NotificationCenter.default.post(name: .init("discoverPlaylistsChanged"), object: nil)
                    dismiss()
                } else {
                    copyMsg = "Löschen fehlgeschlagen"
                }
            }
            if !ok {
                try? await Task.sleep(nanoseconds: 1_600_000_000)
                await MainActor.run { copyMsg = "" }
            }
        }
    }

    // Track aus Playlist entfernen — nur Spotify-Playlists + YouTube-Funde, keine Alben.
    @State private var sortierbar = false
    @State private var showSortieren = false
    /// Songs verschiebbar: eigene Spotify-Playlists (Listen von Spotify selbst nicht) und eigene lokale Listen
    private var canSortTracks: Bool {
        !isAlbum && tracks.count > 1 && ((uri.hasPrefix("spotify:playlist:") && !uri.hasPrefix("spotify:playlist:37i9"))
                                         || (uri.hasPrefix("ytpl:") && sortierbar))
    }
    private var canRemoveTracks: Bool {
        !isAlbum && (uri.hasPrefix("spotify:playlist:") || uri == "yt:finds")
    }
    private func removeTrack(_ t: Track) {
        Haptics.tap()
        Task {
            let ok = await app.api.removeFromPlaylist(playlistUri: uri, trackUri: t.uri)
            await MainActor.run {
                if ok { withAnimation(Motion.spring) { tracks.removeAll { $0.uri == t.uri } } }
                copyMsg = ok ? "Entfernt ✓" : "Entfernen fehlgeschlagen"
            }
            app.flash(ok ? "Aus Playlist entfernt ✓" : "Entfernen fehlgeschlagen")
            if ok {
                // Empfehlungen neu triggern (Server-Cache wurde invalidiert)
                if let fresh = try? await app.api.recommendations(uri), !fresh.isEmpty {
                    await MainActor.run { recs = fresh }
                }
            }
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            await MainActor.run { copyMsg = "" }
        }
    }

    private var metaText: String {
        let total = tracks.reduce(0) { $0 + Int($1.durationSec) }
        let h = total / 3600, m = (total % 3600) / 60
        let dur = total > 0 ? (h > 0 ? "\(h) Std. \(m) Min." : "\(m) Min.") : ""
        if isAlbum {
            // Wie bei Spotify: „Album · Avicii · 2013 · 10 Songs, 47 Min.“
            let kind: String
            switch (albumInfo?.album_type ?? "").lowercased() {
            case "single": kind = "Single"
            case "ep": kind = "EP"
            case "compilation": kind = "Compilation"
            default: kind = "Album"
            }
            let artists = (albumInfo?.artists ?? []).map(\.name).joined(separator: ", ")
            let songs = tracks.isEmpty ? "" : "\(tracks.count) \(tracks.count == 1 ? "Song" : "Songs")" + (dur.isEmpty ? "" : ", \(dur)")
            return [kind, artists, albumInfo?.year ?? "", songs].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        var s = "Playlist · \(tracks.count) Songs"
        if !dur.isEmpty { s += " · " + dur }
        return s
    }

    private func toggleSub() {
        let was = isSubscribed
        isSubscribed.toggle(); Haptics.tap()
        Task { was ? await app.api.unsubscribe(uri: uri) : await app.api.subscribe(uri: uri, name: title) }
        app.flash(was ? "Abo entfernt" : "Abonniert ✓")
    }

    private func startPlaylistRadio() {
        Task {
            guard let r = await app.api.startPlaylistRadio(uri: uri, name: title), r.ok,
                  let puri = r.playlist_uri else { return }
            let tracks: [Track]
            if let direct = r.tracks, !direct.isEmpty {
                tracks = direct
            } else {
                tracks = ((try? await app.api.playlistTracks(puri))?.tracks ?? [])
            }
            guard !tracks.isEmpty else { return }
            player.play(tracks: tracks, contextName: r.name ?? "Radio", contextURI: puri)
        }
    }

    /// "+" auf einer Empfehlung -> Song in die Playlist (wie PWA: /api/add-track).
    private func addRec(_ t: Track) {
        if isAlbum { player.addToQueue(t); Haptics.tap(); app.flash("Zur Warteschlange ✓"); return }
        Task {
            if await app.api.addTrack(playlistURI: uri, track: t, playlistName: title) {
                addedRecs.insert(t.uri); Haptics.tap()
                if !tracks.contains(where: { $0.uri == t.uri }) { tracks.append(t) }   // ans Ende wie PWA
                app.flash("Hinzugefügt ✓")
            } else {
                app.flash("Hinzufügen fehlgeschlagen")
            }
        }
    }

    private func loadMoreRecs() {
        guard !moreLoading else { return }
        moreLoading = true
        Task {
            // Alte ueberspringen + komplett durch neue ersetzen (wie PWA-Refresh)
            let skip = recs.compactMap { $0.uri.split(separator: ":").last.map(String.init) }
            let fresh = (try? await app.api.recommendations(uri, n: 15, skip: skip, unbekannt: recsUnbekannt)) ?? []
            recs = fresh.isEmpty ? ((try? await app.api.recommendations(uri, n: 15, unbekannt: recsUnbekannt)) ?? recs) : fresh
            moreLoading = false
        }
    }

    /// „Nur Unbekanntes“ umschalten: je Profil am Server gespeichert (gilt auch in Web und Programm).
    private func toggleUnbekannt() {
        recsUnbekannt.toggle()
        let an = recsUnbekannt
        unbLaedt = true
        Task {
            await app.api.saveSettings(["recs_unbekannt": an])
            let fresh = (try? await app.api.recommendations(uri, unbekannt: an)) ?? []
            await MainActor.run {
                recs = fresh
                app.cacheSet("recs_\(uri)_\(an ? 1 : 0)", fresh)
                unbLaedt = false
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                // Hero
                VStack(spacing: 14) {
                    Artwork(url: image, size: 210, corner: 6).shadow(color: .black.opacity(0.6), radius: 30, y: 8).padding(.top, 24)
                    Text(title).font(.system(size: 26, weight: .black)).foregroundStyle(Theme.text)
                        .multilineTextAlignment(.center).padding(.horizontal)
                    HStack(spacing: 5) {
                        Text(metaText).font(.system(size: 13)).foregroundStyle(Theme.sub)
                        if isSubscribed && !isAlbum {
                            Text("· Abo").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.accent)
                        }
                    }
                    // Aktions-Reihe
                    HStack(spacing: 10) {
                        GlassSymbolButton(
                            systemName: (!tracks.isEmpty && tracks.allSatisfy { downloads.isDownloaded($0.uri) }) ? "checkmark.circle.fill" : "arrow.down.circle",
                            active: !tracks.isEmpty && tracks.allSatisfy { downloads.isDownloaded($0.uri) },
                            size: 44,
                            symbolSize: 21
                        ) {
                            let all = !tracks.isEmpty && tracks.allSatisfy { downloads.isDownloaded($0.uri) }
                            if all {
                                for t in tracks { downloads.delete(t.uri) }
                            } else {
                                let coll = OfflineCollection(id: uri, name: title, image: image, kind: isAlbum ? "album" : "playlist")
                                Task { for (i, t) in tracks.enumerated() { await downloads.download(t, collection: coll, order: i) } }
                            }
                        }
                        Menu {
                            PlaylistMenu(uri: uri, name: title, isAlbum: isAlbum, onDeleted: { dismiss() },
                                         subscribed: isAlbum ? nil : isSubscribed, onToggleSub: { toggleSub() },
                                         onShare: { showYouTubeShare = true }).equatable()
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(Theme.text)
                                .frame(width: 44, height: 44)
                                .glassButton(glass, shape: Circle(), fallback: Theme.input.opacity(0.92))
                                .contentShape(Circle())
                        }.buttonStyle(.pressable)
                        Spacer()
                        GlassSymbolButton(systemName: "shuffle", size: 44, symbolSize: 20) {
                            if !tracks.isEmpty {
                                player.shuffle = true
                                player.play(tracks: tracks.shuffled(), contextName: title, contextURI: uri)
                            }
                        }
                        Button { if !tracks.isEmpty { player.play(tracks: tracks, startAt: 0, contextName: title, contextURI: uri) } } label: {
                            Image(systemName: "play.fill").font(.system(size: 22, weight: .bold)).foregroundStyle(.black)
                                .frame(width: 58, height: 58)
                                .background(Theme.accent, in: Circle())
                                .shadow(color: Theme.accent.opacity(0.34), radius: 12, y: 3)
                        }.buttonStyle(.pressable)
                    }.padding(.horizontal).padding(.top, 8)
                }
                .padding(.bottom, 16)
                if let a = anhang { PlaylistAnhangView(anhang: a) }
                if let z = zuo, let zeile = z.zeile {
                    Button { if !z.nurOffen { showZuo = true } } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "exclamationmark.circle")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(z.nurOffen ? Theme.sub : Color(red: 1, green: 0.78, blue: 0.34))
                            Text(zeile).font(.system(size: 13)).foregroundStyle(Theme.text)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if !z.nurOffen {
                                Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.sub)
                            }
                        }
                        .padding(.horizontal, 12).padding(.vertical, 10)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable)
                    .padding(.horizontal).padding(.bottom, 8)
                    .accessibilityIdentifier("playlist.zuordnung")
                }
                // Tracks (nummeriert)
                if loading && tracks.isEmpty { SkeletonRows().transition(.opacity) }
                if loadFailed && tracks.isEmpty { LoadFailedView { reload += 1 } }
                LazyVStack(spacing: 0) {
                    ForEach(Array(tracks.enumerated()), id: \.element.id) { idx, t in
                        // Kapitel: Überschrift vor dem ersten Song eines Kapitels
                        if let s = t.section, idx == 0 || tracks[idx - 1].section != s {
                            Text(s).font(.system(size: 19, weight: .heavy)).foregroundStyle(Theme.text)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal).padding(.top, idx == 0 ? 4 : 22).padding(.bottom, 6)
                                .accessibilityAddTraits(.isHeader)
                        }
                        NumberedTrackRow(n: idx + 1, track: t, showCover: !isAlbum, playing: now.track?.id == t.id,
                                         onRemoveFromPlaylist: canRemoveTracks ? { removeTrack(t) } : nil,
                                         selecting: selecting, selected: selected.contains(t.uri)) {
                            if selecting { toggleSel(t.uri) }
                            else { player.play(tracks: tracks, startAt: idx, contextName: title, contextURI: uri) }
                        }
                    }
                }.padding(.top, 6)

                if isAlbum, !tracks.isEmpty, let info = albumInfo, info.releaseText != nil || !(info.copyright ?? []).isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        if let d = info.releaseText {
                            Text(d).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                        }
                        ForEach(info.copyright ?? [], id: \.self) { c in
                            Text(c).font(.system(size: 11)).foregroundStyle(Theme.sub)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal).padding(.top, 18)
                }

                // Leer/Fehler -> erneut versuchen
                if tracks.isEmpty && !loading {
                    VStack(spacing: 12) {
                        Text("Konnte nicht geladen werden").foregroundStyle(Theme.sub)
                        Button { reload += 1 } label: {
                            Label("Erneut versuchen", systemImage: "arrow.clockwise")
                                .font(.system(size: 15, weight: .semibold)).foregroundStyle(.black)
                                .padding(.horizontal, 20).padding(.vertical, 10)
                                .background(Theme.accent).clipShape(Capsule())
                        }
                    }.frame(maxWidth: .infinity).padding(.top, 40)
                }

                // Empfehlungen ("Discover") — wie PWA: Refresh-Icon + "+"-Reihen
                if !recs.isEmpty || recsUnbekannt {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text("Empfehlungen").font(.title3.bold()).foregroundStyle(Theme.text)
                            Spacer()
                            Button { toggleUnbekannt() } label: {
                                Text("Nur Unbekanntes")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(recsUnbekannt ? Color.black : Theme.sub)
                                    .padding(.horizontal, 12).frame(height: 30)
                                    .background(Capsule().fill(recsUnbekannt ? Theme.accent : Color.clear))
                                    .overlay(Capsule().stroke(recsUnbekannt ? Theme.accent : Theme.sub.opacity(0.5), lineWidth: 1))
                                    .contentShape(Capsule())
                            }.buttonStyle(.pressable).disabled(unbLaedt)
                            .accessibilityLabel("Nur Unbekanntes")
                            .accessibilityValue(recsUnbekannt ? "an" : "aus")
                            // 42 pt breit wie die Plus-Knöpfe darunter, so stehen alle auf einer Linie
                            if moreLoading { ProgressView().tint(Theme.accent).frame(width: 42, height: 42) }
                            else {
                                Button { loadMoreRecs() } label: {
                                    Image(systemName: "arrow.triangle.2.circlepath")
                                        .font(.system(size: 19, weight: .semibold)).foregroundStyle(Theme.text)
                                        .frame(width: 42, height: 42).contentShape(Rectangle())
                                }.buttonStyle(.pressable).accessibilityLabel("Neue Empfehlungen")
                            }
                        }.padding(.horizontal).padding(.top, 8)
                        Text(recsUnbekannt ? "Nur Songs, die du noch nie gehört hast und die in keiner deiner Playlists stehen"
                             : (isAlbum ? "Ähnliche Songs" : "Basierend auf den Songs deiner Playlist"))
                            .font(.system(size: 13)).foregroundStyle(Theme.sub)
                            .padding(.horizontal).padding(.bottom, 4)
                        if recs.isEmpty && !unbLaedt {
                            Text("Hier ist gerade nichts dabei, das du noch nicht kennst.")
                                .font(.system(size: 14)).foregroundStyle(Theme.sub)
                                .padding(.horizontal).padding(.vertical, 12)
                        }
                        ForEach(Array(recs.enumerated()), id: \.offset) { i, t in
                            RecRow(track: t, playing: now.track?.id == t.id,
                                   added: addedRecs.contains(t.uri),
                                   add: { addRec(t) },
                                   play: { player.play(tracks: recs, startAt: i, contextName: "Empfehlungen", contextURI: uri) },
                                   selecting: selecting, selected: selected.contains(t.uri),
                                   selectTap: { toggleSel(t.uri) })
                        }
                    }.padding(.top, 14)
                }
                Color.clear.frame(height: 130)
            }
        }
        .scrollContentBackground(.hidden)
        .animation(.easeOut(duration: 0.25), value: tracks.isEmpty)
        .refreshable { await refreshAll() }
        .onReceive(NotificationCenter.default.publisher(for: .init("discoverPlaylistsChanged"))) { _ in
            Task { await refreshAll() }   // z.B. nach Umbenennen/Aenderung -> offene Playlist auffrischen
        }
        .background(
            // Gradient als ScrollView-Hintergrund: bleedet hinter die Notch (kein Clipping);
            // Cover bleibt korrekt unter der Toolbar, da die ScrollView die Safe-Area respektiert.
            LinearGradient(stops: [
                .init(color: hero, location: 0),
                .init(color: hero, location: 0.16),
                .init(color: hero.opacity(0.32), location: 0.34),
                .init(color: Theme.bg, location: 0.52)],
                startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        )
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left").font(.system(size: 18, weight: .semibold)).foregroundStyle(hero.isLight ? .black : Theme.text)
                }.accessibilityLabel("Zurück")
            }
            if !isAlbum {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { toggleSub() } label: {
                        Image(systemName: isSubscribed ? "bell.fill" : "bell")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(isSubscribed ? Theme.accent : (hero.isLight ? .black : Theme.text))
                    }
                }
            }
            if canSortTracks && !selecting {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSortieren = true } label: {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: 16, weight: .semibold)).foregroundStyle(hero.isLight ? .black : Theme.text)
                    }
                    .accessibilityLabel("Reihenfolge ändern")
                    .accessibilityIdentifier("playlist.sortieren")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { selecting.toggle(); if !selecting { selected = [] } } label: {
                    Image(systemName: selecting ? "xmark.circle" : "checklist")
                        .font(.system(size: 17, weight: .semibold)).foregroundStyle(selecting ? Theme.accent : (hero.isLight ? .black : Theme.text))
                }
            }
        }
        .overlay(alignment: .bottom) {
            if selecting && !selected.isEmpty {
                Button { showMultiAdd = true } label: {
                    Label("Zu Playlist hinzufügen (\(selected.count))", systemImage: "plus.circle.fill")
                        .font(.system(size: 16, weight: .semibold)).foregroundStyle(.black)
                        .padding(.horizontal, 22).padding(.vertical, 14)
                        .background(Theme.accent).clipShape(Capsule())
                        .shadow(color: .black.opacity(0.45), radius: 12, y: 4)
                }.padding(.bottom, 150)
            }
        }
        .sheet(isPresented: $showMultiAdd, onDismiss: { selecting = false; selected = [] }) {
            AddToPlaylistSheet(tracks: selectedTracks).environmentObject(app)
        }
        .sheet(isPresented: $showSortieren) {
            PlaylistSortierenSheet(uri: uri, title: title, tracks: $tracks)
                .environmentObject(app).environmentObject(player)
        }
        .sheet(isPresented: $showYouTubeShare) {
            YouTubePlaylistExportSheet(uri: uri, name: title).environmentObject(app)
        }
        .sheet(isPresented: $showZuo, onDismiss: { zuoRunde += 1 }) {
            ZuordnungKlaerenSheet(tracks: tracks, stand: zuo?.stand ?? [:])
                .environmentObject(app).environmentObject(player)
        }
        .task(id: "\(uri)|\(tracks.count)|\(loadedReload ?? -1)|\(zuoRunde)") {
            // Zeile „412 sicher · 6 unsicher · 2 ohne Quelle“ wie am PC. Solange etwas offen ist,
            // alle 15 s nachfragen, höchstens 10 Minuten; endet von selbst, wenn die Seite zu ist.
            guard !isAlbum, uri.hasPrefix("spotify:"), !tracks.isEmpty else { zuo = nil; return }
            for runde in 0...40 {
                guard let z = await app.api.zuordnung(tracks), !Task.isCancelled else { return }
                zuo = z
                if z.offen == 0 || runde == 40 { return }
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                if Task.isCancelled { return }
            }
        }
        .overlay(alignment: .bottom) {
            if !copyMsg.isEmpty {
                Text(copyMsg).font(.system(size: 14, weight: .semibold)).foregroundStyle(.black)
                    .padding(.horizontal, 18).padding(.vertical, 10)
                    .background(Theme.accent).clipShape(Capsule()).padding(.bottom, 150)
            }
        }
        .confirmationDialog("Playlist löschen?", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("Löschen", role: .destructive) { deletePlaylist() }
            Button("Abbrechen", role: .cancel) {}
        } message: { Text("„\(title)“ wird aus deiner Bibliothek entfernt.") }
        .task(id: reload) {
            // Zurueck von einer Unterseite: Liste und Scrollstand bleiben stehen
            guard loadedReload != reload else { return }
            loading = true; tracks = []; loadFailed = false
            // Kopf nebenher laden, die Songs warten nicht darauf
            Task {
                if !isAlbum { isSubscribed = (try? await app.api.subscriptions())?.contains { $0.uri == uri } ?? false }
            }
            Task {
                let absImg = image.flatMap { app.api.absoluteURL($0)?.absoluteString } ?? image
                if let c = await averageColor(absImg) { hero = c }
            }
            let first = isAlbum ? try? await app.api.albumTracks(uri) : try? await app.api.playlistTracks(uri, check: true)
            if isAlbum { albumInfo = first }
            anhang = isAlbum ? nil : first?.anhang
            sortierbar = first?.sortierbar ?? false
            var answered = first != nil
            var t = first?.tracks ?? []
            // Fallback: History-Items sind manchmal falsch klassifiziert (Album<->Playlist)
            if t.isEmpty {
                let alt = isAlbum ? try? await app.api.playlistTracks(uri, check: true) : try? await app.api.albumTracks(uri)
                if alt != nil { answered = true }
                if let alt = alt?.tracks, !alt.isEmpty { t = alt }
            }
            if Task.isCancelled { return }
            tracks = t; loading = false
            loadFailed = !answered
            if answered { loadedReload = reload }
            let warm = t
            Task { await app.api.prewarmPlaylist(warm) }   // Server-Vorladen wie PWA
        }
        .task(id: reload) {
            guard recsReload != reload else { return }
            // Cache-first: sofort die letzten Empfehlungen zeigen, dann im Hintergrund auffrischen
            let ckey = "recs_\(uri)_\(recsUnbekannt ? 1 : 0)"
            if recs.isEmpty, let cached = app.cacheGet(ckey, [Track].self) { recs = cached }
            if let fresh = try? await app.api.recommendations(uri, unbekannt: recsUnbekannt), !fresh.isEmpty {
                recs = fresh
                app.cacheSet(ckey, fresh)
                recsReload = reload
            }
        }
    }
    /// Pull-to-Refresh: Playlist-Inhalt frisch von Spotify (Cache umgehen -> Phantome/stale weg) + Recs neu.
    private func refreshAll() async {
        if let r = try? await (isAlbum ? app.api.albumTracks(uri) : app.api.playlistTracks(uri, check: true, force: true)),
           !r.tracks.isEmpty {
            await MainActor.run { tracks = r.tracks }
        }
        if let fresh = try? await app.api.recommendations(uri, nocache: true, unbekannt: recsUnbekannt), !fresh.isEmpty {
            await MainActor.run { recs = fresh; app.cacheSet("recs_\(uri)_\(recsUnbekannt ? 1 : 0)", fresh) }
        }
    }
}


/// „Zuordnung klären“: erst die Songs ohne Quelle, dann die unsicheren. Tipp öffnet „Match von Hand fixen“.
struct ZuordnungKlaerenSheet: View {
    let tracks: [Track]
    let stand: [String: String]
    @EnvironmentObject var app: AppState
    @EnvironmentObject var player: PlayerController
    @Environment(\.dismiss) private var dismiss
    @State private var fix: Track?

    private var gruppen: [(String, [Track])] {
        let ohne = tracks.filter { stand[$0.uri] == "o" }
        let unsicher = tracks.filter { stand[$0.uri] == "u" }
        return [("Ohne Quelle", ohne), ("Unsicher", unsicher)].filter { !$0.1.isEmpty }
    }

    var body: some View {
        NavigationStack {
            List {
                if gruppen.isEmpty {
                    Text("Alles geklärt.").foregroundStyle(Theme.sub).listRowBackground(Color.clear)
                }
                ForEach(gruppen, id: \.0) { name, liste in
                    Section(name) {
                        ForEach(liste, id: \.id) { t in
                            Button { fix = t } label: {
                                HStack(spacing: 12) {
                                    Artwork(url: t.image, size: 40, corner: 4)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(t.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                                        Text(t.artist).font(.system(size: 13)).foregroundStyle(Theme.sub).lineLimit(1)
                                    }
                                    Spacer(minLength: 4)
                                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.sub)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            .listRowBackground(Color.clear)
                        }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Theme.bg)
            .navigationTitle("Zuordnung klären").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Fertig") { dismiss() } }
            }
            .sheet(item: $fix) { t in YTMatchSheet(track: t).environmentObject(app).environmentObject(player) }
        }
        .presentationDetents([.medium, .large])
    }
}


struct YouTubePlaylistExportSheet: View {
    let uri: String
    let name: String
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var checking = true
    @State private var connected = false
    @State private var configured = true
    @State private var authURL = ""
    @State private var publicList = false
    @State private var busy = false
    @State private var message = ""
    @State private var resultURL = ""
    @State private var exported = 0
    @State private var total = 0
    @State private var missing = 0

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    Image(systemName: "play.rectangle.fill")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(Color(hex6: 0xFF3B30))
                        .frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Playlist teilen").font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.text)
                        Text(name).font(.system(size: 13)).foregroundStyle(Theme.sub).lineLimit(1)
                    }
                    Spacer()
                }

                Text("Erstellt eine nicht gelistete YouTube-Playlist mit gleicher Reihenfolge wie in Discover. Jeder mit Link kann sie öffnen.")
                    .font(.system(size: 14)).foregroundStyle(Theme.sub)

                Toggle("Oeffentlich statt nicht gelistet", isOn: $publicList)
                    .tint(Theme.accent)
                    .disabled(busy)

                if checking {
                    HStack { ProgressView().tint(Theme.accent); Text("Prüfe YouTube-Verbindung …").foregroundStyle(Theme.sub) }
                } else if !configured {
                    Text("YouTube OAuth ist am Server noch nicht konfiguriert.")
                        .font(.system(size: 14, weight: .semibold)).foregroundStyle(Color(hex6: 0xFF6B6B))
                } else if !connected {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("YouTube muss einmal verbunden werden.")
                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                        Button { openAuth() } label: {
                            Label("Google-Login öffnen", systemImage: "link")
                                .font(.system(size: 16, weight: .semibold)).foregroundStyle(.black)
                                .frame(maxWidth: .infinity).padding(.vertical, 13)
                                .background(Theme.accent).clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                        Button { copyAuth() } label: {
                            Label("Login-Link kopieren", systemImage: "doc.on.doc")
                                .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                                .frame(maxWidth: .infinity).padding(.vertical, 11)
                                .background(Theme.input).clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    }
                } else {
                    Button { exportNow() } label: {
                        HStack {
                            if busy { ProgressView().tint(.black) }
                            Text(busy ? "Erstelle Playlist..." : "YouTube-Playlist erstellen")
                        }
                        .font(.system(size: 16, weight: .semibold)).foregroundStyle(.black)
                        .frame(maxWidth: .infinity).padding(.vertical, 13)
                        .background(Theme.accent).clipShape(RoundedRectangle(cornerRadius: 8))
                    }.disabled(busy)
                }

                if !resultURL.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Link kopiert").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.text)
                        Text("\(exported)/\(total) Songs exportiert" + (missing > 0 ? ", \(missing) ohne Treffer" : ""))
                            .font(.system(size: 13)).foregroundStyle(Theme.sub)
                        Button { UIPasteboard.general.string = resultURL; app.flash("Link kopiert") } label: {
                            Label("Nochmal kopieren", systemImage: "doc.on.doc")
                        }.foregroundStyle(Theme.accent)
                    }
                }

                if !message.isEmpty {
                    Text(message).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.sub)
                }
                Spacer()
            }
            .padding()
            .background(Theme.bg)
            .navigationTitle("YouTube Export").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Fertig") { dismiss() }.foregroundStyle(Theme.accent) } }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .task { await loadStatus() }
    }

    private func loadStatus() async {
        checking = true
        let st = await app.api.youtubeOAuthStatus()
        configured = st?.configured ?? false
        connected = st?.connected ?? false
        authURL = st?.auth_url ?? ""
        checking = false
    }
    private func openAuth() {
        guard let url = URL(string: authURL), !authURL.isEmpty else { return }
        UIApplication.shared.open(url)
    }
    private func copyAuth() {
        UIPasteboard.general.string = authURL
        app.flash("Login-Link kopiert")
    }
    private func exportNow() {
        busy = true; message = ""; resultURL = ""
        Task {
            guard let r = await app.api.exportPlaylistToYouTube(uri: uri, name: name, publicList: publicList) else {
                busy = false; message = "Export fehlgeschlagen"; return
            }
            if r.needs_auth == true {
                authURL = r.auth_url ?? authURL
                connected = false
                busy = false
                message = "Bitte YouTube zuerst verbinden."
                return
            }
            guard r.ok, let url = r.url else {
                busy = false
                message = r.error ?? "Export fehlgeschlagen"
                return
            }
            resultURL = url
            exported = r.exported ?? 0
            total = r.total ?? 0
            missing = r.missing?.count ?? 0
            UIPasteboard.general.string = url
            app.flash("YouTube-Link kopiert")
            busy = false
        }
    }
}

// MARK: - Podcast
struct PodcastView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.playerRef) private var playerRef
    private var player: PlayerController { playerRef! }
    @EnvironmentObject var now: NowPlayingState
    @EnvironmentObject var downloads: DownloadManager
    @Environment(\.dismiss) private var dismiss
    let uri: String; let title: String; let image: String?
    @State private var resp: PodcastResponse?
    @State private var retry = 0
    @State private var loading = true
    @State private var hero: Color = Theme.elev

    // Hörbücher kommen ohne Namen oder mit dem Platzhalter „Podcast“
    private var showName: String {
        let n = resp?.show?.name ?? ""
        return n.isEmpty || n == "Podcast" ? title : n
    }
    private var showImage: String? { resp?.show?.image ?? image }
    private var noEpisodes: Bool { resp != nil && resp?.episodes.isEmpty == true }
    private var episodeTracks: [Track] { (resp?.episodes ?? []).map { $0.track(podcast: showName, fallbackImage: showImage) } }
    private var allDownloaded: Bool { !episodeTracks.isEmpty && episodeTracks.allSatisfy { downloads.isDownloaded($0.uri) } }
    private var anyDownloaded: Bool { episodeTracks.contains { downloads.isDownloaded($0.uri) } }
    private var podcastColl: OfflineCollection { OfflineCollection(id: uri, name: showName, image: showImage, kind: "podcast") }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                VStack(spacing: 12) {
                    PodcastFlipCard(image: showImage, description: resp?.show?.description, hero: hero)
                        .padding(.top, 24)
                    Text(showName).font(.system(size: 22, weight: .black)).foregroundStyle(Theme.text)
                        .multilineTextAlignment(.center).padding(.horizontal)
                    if let pub = resp?.show?.publisher, !pub.isEmpty {
                        Text(pub).font(.system(size: 13)).foregroundStyle(Theme.sub)
                    }
                    HStack(spacing: 10) {
                        if let r = resp?.show?.rating, r > 0 {
                            Label(String(format: "%.1f", r), systemImage: "star.fill")
                                .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.accent)
                        }
                        if !noEpisodes {
                            Text("\(resp?.episodes.count ?? 0) Folgen").font(.system(size: 13)).foregroundStyle(Theme.sub)
                        }
                    }
                    Text("Cover antippen für Beschreibung").font(.system(size: 11)).foregroundStyle(Theme.mute)

                    if noEpisodes {
                        Text("Hierzu liefert Spotify keine Folgen. Hörbücher lassen sich nur bei Spotify abspielen.")
                            .font(.system(size: 14)).foregroundStyle(Theme.sub)
                            .multilineTextAlignment(.center).padding(.horizontal, 32).padding(.top, 8)
                        if let id = uri.split(separator: ":").last, let url = URL(string: "https://open.spotify.com/show/\(id)") {
                            Link("Auf Spotify öffnen", destination: url)
                                .font(.system(size: 14, weight: .semibold)).foregroundStyle(.black)
                                .padding(.horizontal, 18).padding(.vertical, 10)
                                .background(Theme.accent).clipShape(Capsule()).padding(.top, 6)
                        }
                    } else if resp != nil {
                    Button {
                        if anyDownloaded { for t in episodeTracks { downloads.delete(t.uri) } }
                        else { Task { for (i, t) in episodeTracks.enumerated() { await downloads.download(t, collection: podcastColl, order: i) } } }
                    } label: {
                        Label(anyDownloaded ? "Heruntergeladene entfernen" : "Alle Folgen herunterladen",
                              systemImage: anyDownloaded ? "trash" : "arrow.down.circle")
                            .font(.system(size: 14, weight: .semibold)).foregroundStyle(anyDownloaded ? Theme.text : .black)
                            .padding(.horizontal, 18).padding(.vertical, 10)
                            .background(anyDownloaded ? Theme.input : Theme.accent).clipShape(Capsule())
                    }.padding(.top, 6)
                    }
                }.frame(maxWidth: .infinity).padding(.bottom, 16)

                LazyVStack(spacing: 0) {
                    ForEach(Array((resp?.episodes ?? []).enumerated()), id: \.element.id) { i, ep in
                        EpisodeRow(ep: ep, track: ep.track(podcast: showName, fallbackImage: showImage),
                                   collection: podcastColl, order: i,
                                   playing: now.track?.uri == ep.uri) {
                            let q = (resp?.episodes ?? []).map { $0.track(podcast: showName, fallbackImage: showImage) }
                            player.play(tracks: q, startAt: i, contextName: showName, contextURI: uri)
                        }
                    }
                }.padding(.top, 6)
                Color.clear.frame(height: 130)
            }
        }
        .scrollContentBackground(.hidden)
        .background(
            LinearGradient(stops: [
                .init(color: hero, location: 0),
                .init(color: hero, location: 0.16),
                .init(color: hero.opacity(0.32), location: 0.34),
                .init(color: Theme.bg, location: 0.52)],
                startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        )
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar { ToolbarItem(placement: .topBarLeading) {
            Button { dismiss() } label: { Image(systemName: "chevron.left").font(.system(size: 18, weight: .semibold)).foregroundStyle(hero.isLight ? .black : Theme.text) }
                .accessibilityLabel("Zurück")
        } }
        .overlay {
            if loading { LoadingView() } else if resp == nil { LoadFailedView { retry += 1 } }
        }
        .animation(.easeOut(duration: 0.25), value: loading)
        .task(id: retry) {
            if resp != nil { return }
            loading = true
            let absImg = image.flatMap { app.api.absoluteURL($0)?.absoluteString } ?? image
            if let c = await averageColor(absImg) { hero = c }
            resp = try? await app.api.podcast(uri)
            if Task.isCancelled { return }
            loading = false
        }
    }
}

// MARK: - Podcast-Cover, das zur Beschreibung umklappt (Flip-Card)
struct PodcastFlipCard: View {
    let image: String?
    let description: String?
    var hero: Color = Theme.elev
    @State private var flipped = false
    private let side: CGFloat = 230

    var body: some View {
        ZStack {
            Artwork(url: image, size: side, corner: 12)
                .opacity(flipped ? 0 : 1)
            back
                .opacity(flipped ? 1 : 0)
                .rotation3DEffect(.degrees(180), axis: (x: 0, y: 1, z: 0))   // Text nicht gespiegelt
        }
        .rotation3DEffect(.degrees(flipped ? 180 : 0), axis: (x: 0, y: 1, z: 0))
        .animation(.easeInOut(duration: 0.5), value: flipped)
        .shadow(color: .black.opacity(0.5), radius: 24, y: 8)
        .onTapGesture { flipped.toggle() }
    }

    private var back: some View {
        ScrollView {
            Text((description?.isEmpty == false) ? description! : "Keine Beschreibung verfügbar.")
                .font(.system(size: 13)).foregroundStyle(Theme.text)
                .frame(maxWidth: .infinity, alignment: .leading).padding(14)
        }
        .frame(width: side, height: side)
        .background(LinearGradient(colors: [hero.opacity(0.95), Theme.elev], startPoint: .top, endPoint: .bottom))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

struct EpisodeRow: View {
    let ep: Episode; let track: Track; var collection: OfflineCollection? = nil; var order: Int? = nil; let playing: Bool; let tap: () -> Void
    @EnvironmentObject var downloads: DownloadManager
    private var durText: String {
        let s = (ep.duration_ms ?? 0) / 1000
        let h = s / 3600, m = (s % 3600) / 60
        return h > 0 ? "\(h) Std. \(m) Min." : "\(m) Min."
    }
    private var dateText: String {
        guard let d = ep.release_date, !d.isEmpty else { return "" }
        let inF = DateFormatter(); inF.dateFormat = "yyyy-MM-dd"; inF.locale = Locale(identifier: "en_US_POSIX")
        guard let date = inF.date(from: d) else { return d }
        let out = DateFormatter(); out.locale = Locale(identifier: "de_DE"); out.dateFormat = "d. MMM yyyy"
        return out.string(from: date)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                Artwork(url: ep.image, size: 56, corner: 6)
                VStack(alignment: .leading, spacing: 4) {
                    if !dateText.isEmpty {
                        Text(dateText).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.sub)
                    }
                    Text(ep.name).font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(playing ? Theme.accent : Theme.text).lineLimit(2)
                    if let d = ep.description, !d.isEmpty {
                        Text(d).font(.system(size: 13)).foregroundStyle(Theme.sub).lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 14) {
                Image(systemName: "play.circle.fill").font(.system(size: 30))
                    .foregroundStyle(playing ? Theme.accent : Theme.text)
                Text(durText).font(.system(size: 12)).foregroundStyle(Theme.sub)
                Spacer()
                if downloads.isBusy(track.uri) {
                    ProgressView(value: downloads.progress(for: track.uri))
                        .progressViewStyle(.linear).tint(Theme.accent).frame(width: 70)
                } else {
                    Button { downloads.toggle(track, collection: collection, order: order) } label: {
                        Image(systemName: downloads.isDownloaded(track.uri) ? "checkmark.circle.fill" : "arrow.down.circle")
                            .font(.system(size: 22))
                            .foregroundStyle(downloads.isDownloaded(track.uri) ? Theme.accent : Theme.sub)
                    }.buttonStyle(.pressable).frame(width: 44, height: 44).contentShape(Rectangle())
                }
            }
        }.padding(.vertical, 12).padding(.horizontal)
        .contentShape(Rectangle())
        .onTapGesture(perform: tap)
        .overlay(Rectangle().fill(Theme.input).frame(height: 0.5), alignment: .bottom)
    }
}

// MARK: - Offline-Ordner (gruppierte Downloads)

/// Zeile fuer eine Offline-Sammlung (Playlist/Album/Podcast) im Offline-Tab.
struct OfflineFolderRow: View {
    let collection: OfflineCollection
    let count: Int
    let cover: String?
    private var unit: String { collection.kind == "podcast" ? "Folgen" : "Songs" }
    var body: some View {
        HStack(spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                Artwork(url: cover ?? collection.image, size: 52, corner: 6)
                Image(systemName: collection.kind == "podcast" ? "mic.fill" : "folder.fill")
                    .font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                    .padding(4).background(Theme.accent).clipShape(Circle())
                    .offset(x: 4, y: 4)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(collection.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                Text("\(count) \(unit)").font(.system(size: 12)).foregroundStyle(Theme.sub)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.mute)
        }
        .padding(.horizontal, 16).padding(.vertical, 8).contentShape(Rectangle())
    }
}

/// Inhalt eines Offline-Ordners — die heruntergeladenen Folgen/Songs einer Sammlung.
/// Auch ohne Verbindung verfuegbar (alles aus dem lokalen Download-Index).
struct OfflineCollectionView: View {
    @Environment(\.playerRef) private var playerRef
    private var player: PlayerController { playerRef! }
    @EnvironmentObject var now: NowPlayingState
    @EnvironmentObject var downloads: DownloadManager
    let collection: OfflineCollection
    private var items: [Track] { downloads.collectionTracks(collection.id) }
    private var unit: String { collection.kind == "podcast" ? "Folgen" : "Songs" }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                VStack(spacing: 12) {
                    Artwork(url: items.first?.image ?? collection.image, size: 190, corner: 8)
                        .shadow(color: .black.opacity(0.5), radius: 24, y: 8).padding(.top, 24)
                    Text(collection.name).font(.system(size: 22, weight: .black)).foregroundStyle(Theme.text)
                        .multilineTextAlignment(.center).padding(.horizontal)
                    Text("\(items.count) \(unit) · offline").font(.system(size: 13)).foregroundStyle(Theme.sub)
                    HStack(spacing: 12) {
                        Button {
                            if !items.isEmpty { player.play(tracks: items, startAt: 0, contextName: collection.name, contextURI: collection.id) }
                        } label: {
                            Label("Abspielen", systemImage: "play.fill")
                                .font(.system(size: 14, weight: .semibold)).foregroundStyle(.black)
                                .padding(.horizontal, 22).padding(.vertical, 10).background(Theme.accent).clipShape(Capsule())
                        }
                        Button {
                            if !items.isEmpty { player.shuffle = true; player.play(tracks: items.shuffled(), contextName: collection.name, contextURI: collection.id) }
                        } label: {
                            Image(systemName: "shuffle").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.text)
                                .frame(width: 44, height: 44).background(Theme.input).clipShape(Circle())
                        }
                    }.padding(.top, 4)
                }.frame(maxWidth: .infinity).padding(.bottom, 16)

                LazyVStack(spacing: 2) {
                    ForEach(Array(items.enumerated()), id: \.offset) { i, t in
                        TrackRow(track: t, playing: now.track?.id == t.id) {
                            player.play(tracks: items, startAt: i, contextName: collection.name, contextURI: collection.id)
                        }
                    }
                }
                Color.clear.frame(height: 130)
            }
        }
        .scrollContentBackground(.hidden).background(Theme.bg)
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
    }
}

struct NumberedTrackRow: View {
    let n: Int; let track: Track; var showCover: Bool = true; let playing: Bool
    var onRemoveFromPlaylist: (() -> Void)? = nil
    var selecting: Bool = false
    var selected: Bool = false
    let tap: () -> Void
    @State private var showArtist = false
    @State private var showAlbum = false
    @State private var showAddPlaylist = false
    @State private var showSendUser = false
    @State private var showFixYT = false
    var body: some View {
        HStack(spacing: 12) {
            if selecting {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22)).foregroundStyle(selected ? Theme.accent : Theme.mute).frame(width: 24)
                    .contentTransition(.symbolEffect(.replace))
            } else {
                Text("\(n)").font(.system(size: 14).monospacedDigit()).foregroundStyle(playing ? Theme.accent : Theme.sub)
                    .lineLimit(1)
                    .frame(width: n >= 1000 ? 42 : (n >= 100 ? 33 : 24), alignment: .trailing)
            }
            if showCover { Artwork(url: track.image, size: 50, corner: 4) }
            VStack(alignment: .leading, spacing: 2) {
                Text(track.name).font(.system(size: 16, weight: .regular))
                    .foregroundStyle(playing ? Theme.accent : Theme.text).lineLimit(1)
                    .accessibilityAddTraits(playing ? .isSelected : [])
                Text(track.artist).font(.system(size: 14)).foregroundStyle(Theme.sub).lineLimit(1)
            }
            Spacer()
            if !selecting {
                if track.downloaded == true {
                    Image(systemName: "checkmark").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.accent)
                }
                Menu {
                    TrackMenu(track: track, onShowArtist: { showArtist = true }, onShowAlbum: { showAlbum = true }, onAddToPlaylist: { showAddPlaylist = true }, onSendToUser: { showSendUser = true }, onFixYTMatch: { showFixYT = true }, onRemoveFromPlaylist: onRemoveFromPlaylist).equatable()
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 16)).foregroundStyle(Theme.mute)
                        .frame(width: 46, height: 46).contentShape(Rectangle())
                }.buttonStyle(.pressable)
            }
        }.padding(.vertical, 9).padding(.horizontal)
            .background(playing ? Theme.accent.opacity(0.08) : .clear)
            .contentShape(Rectangle())
            .onTapGesture(perform: tap)
            .contextMenu { TrackMenu(track: track, onShowArtist: { showArtist = true }, onShowAlbum: { showAlbum = true }, onAddToPlaylist: { showAddPlaylist = true }, onSendToUser: { showSendUser = true }, onFixYTMatch: { showFixYT = true }, onRemoveFromPlaylist: onRemoveFromPlaylist).equatable() }
            .trackNavSheets(track: track, showArtist: $showArtist, showAlbum: $showAlbum, showAddPlaylist: $showAddPlaylist, showSendUser: $showSendUser, showFixYT: $showFixYT)
    }
}

struct RecRow: View {
    let track: Track; let playing: Bool; let added: Bool; let add: () -> Void; let play: () -> Void
    var selecting: Bool = false
    var selected: Bool = false
    var selectTap: (() -> Void)? = nil
    var body: some View {
        HStack(spacing: 12) {
            if selecting {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22)).foregroundStyle(selected ? Theme.accent : Theme.mute)
                    .contentTransition(.symbolEffect(.replace))
            }
            Artwork(url: track.image, size: 50, corner: 4)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.name).font(.system(size: 15)).foregroundStyle(playing ? Theme.accent : Theme.text).lineLimit(1)
                Text(track.artist).font(.system(size: 13)).foregroundStyle(Theme.sub).lineLimit(1)
            }
            Spacer()
            if !selecting {
                Button(action: add) {
                    Image(systemName: added ? "checkmark.circle.fill" : "plus.circle")
                        .font(.system(size: 24)).foregroundStyle(added ? Theme.accent : Theme.text)
                        .contentTransition(.symbolEffect(.replace))
                        .symbolEffect(.bounce, value: added)
                        .animation(Motion.spring, value: added)
                        .frame(width: 42, height: 42).contentShape(Rectangle())
                }.buttonStyle(.pressable).disabled(added)
            }
        }
        .padding(.vertical, 8).padding(.horizontal).contentShape(Rectangle())
        .onTapGesture { if selecting { selectTap?() } else { play() } }
        .trackContextMenu(track)
    }
}

struct YTBadge: View {
    var body: some View {
        Text("YT")
            .font(.system(size: 9, weight: .heavy)).foregroundStyle(.white)
            .padding(.horizontal, 4).padding(.vertical, 1)
            .background(Color(hex6: 0xFF0000)).clipShape(RoundedRectangle(cornerRadius: 3))
    }
}

struct TrackRow: View {
    let track: Track; let playing: Bool
    var selecting: Bool = false
    var selected: Bool = false
    let tap: () -> Void
    @State private var showArtist = false
    @State private var showAlbum = false
    @State private var showAddPlaylist = false
    @State private var showSendUser = false
    @State private var showFixYT = false
    var body: some View {
        HStack(spacing: 12) {
            if selecting {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22)).foregroundStyle(selected ? Theme.accent : Theme.mute)
                    .contentTransition(.symbolEffect(.replace))
            }
            Artwork(url: track.image, size: 52, corner: 4)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(track.name).font(.system(size: 16))
                        .foregroundStyle(playing ? Theme.accent : Theme.text).lineLimit(1)
                        .accessibilityAddTraits(playing ? .isSelected : [])
                    if track.uri.hasPrefix("yt:") { YTBadge() }
                }
                Text(track.artist).font(.system(size: 14)).foregroundStyle(Theme.sub).lineLimit(1)
            }
            Spacer()
            if !selecting {
                if track.downloaded == true {
                    Image(systemName: "arrow.down.circle.fill").font(.system(size: 15)).foregroundStyle(Theme.accent.opacity(0.7))
                }
                Menu {
                    TrackMenu(track: track, onShowArtist: { showArtist = true }, onShowAlbum: { showAlbum = true }, onAddToPlaylist: { showAddPlaylist = true }, onSendToUser: { showSendUser = true }, onFixYTMatch: { showFixYT = true }).equatable()
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 16)).foregroundStyle(Theme.mute)
                        .frame(width: 46, height: 46).contentShape(Rectangle())
                }.buttonStyle(.pressable)
            }
        }.padding(.vertical, 9).padding(.horizontal)
            .contentShape(Rectangle())
            .onTapGesture(perform: tap)
            .contextMenu { TrackMenu(track: track, onShowArtist: { showArtist = true }, onShowAlbum: { showAlbum = true }, onAddToPlaylist: { showAddPlaylist = true }, onSendToUser: { showSendUser = true }, onFixYTMatch: { showFixYT = true }).equatable() }
            .trackNavSheets(track: track, showArtist: $showArtist, showAlbum: $showAlbum, showAddPlaylist: $showAddPlaylist, showSendUser: $showSendUser, showFixYT: $showFixYT)
    }
}

struct SectionHeader: View {
    let t: String; init(_ t: String) { self.t = t }
    var body: some View {
        Text(t).font(.title3.bold()).foregroundStyle(Theme.text).padding(.horizontal).padding(.top, 8)
    }
}

// MARK: - Now-Playing-Bar
struct NowPlayingBar: View {
    @EnvironmentObject var player: PlayerController
    @EnvironmentObject var clock: PlaybackClock
    @Environment(\.liquidGlass) private var glass
    @Binding var showPlayer: Bool
    @EnvironmentObject var sync: SyncManager
    @State private var showDevices = false
    @State private var showQueue = false
    @State private var miniPlayCenter: CGPoint?
    private var remote: RemoteState? { sync.remote }
    /// Spielt ein anderes Gerät, zeigt die Leiste dessen Song. Bei „Gleichzeitig auf mehreren
    /// Geräten“ geht der eigene Song vor, sobald hier einer geladen ist.
    private var showRemote: Bool { remote?.track != nil && !(sync.multiDevice && player.hasContent) }
    private let swipeThreshold: CGFloat = 55
    private var progress: Double {
        if showRemote, let d = remote?.duration, d > 0, let p = remote?.position {
            return min(1, max(0, p / d))
        }
        guard !player.isRadio, clock.duration > 0 else { return 0 }
        return min(1, max(0, clock.time / clock.duration))
    }
    private var bufferLabel: String {
        switch player.source {
        case "youtube":   return "Laedt von YouTube..."
        case "navidrome": return "Laedt aus Bibliothek..."
        case "offline":   return "Laedt offline..."
        case "buffer":    return "Laedt aus Buffer..."
        default:           return "Laedt..."
        }
    }
    private var sourceIcon: (name: String, color: Color) {
        switch player.source {
        case "youtube":   return ("play.rectangle.fill", Color(hex6: 0xFF3B30))
        case "navidrome": return ("music.note.house.fill", Theme.accent)
        case "offline":   return ("arrow.down.circle.fill", Color(hex6: 0x4A90E2))
        case "buffer":    return ("bolt.horizontal.circle.fill", Color(hex6: 0x1DB954))
        default:           return ("music.note", Theme.sub)
        }
    }
    var body: some View {
        if showRemote || player.hasContent {
            HStack(spacing: 12) {
                Artwork(url: showRemote ? remote?.track?.image : player.displayImage, size: 44, corner: 9)
                    .zoomQuelle("player")
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        if !showRemote && player.laufNeu { NeuZeichen(groesse: 15) }
                        Text(showRemote ? (remote?.track?.name ?? "") : player.displayTitle)
                            .font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.text).lineLimit(1)
                    }
                    HStack(spacing: 5) {
                        if showRemote {
                            Image(systemName: "wifi").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.accent)
                            Text("Auf \(remote?.device_name ?? "Gerät")").font(.caption).foregroundStyle(Theme.accent).lineLimit(1)
                        } else if (player.loading || player.buffering) && !player.isRadio {
                            ProgressView().controlSize(.mini).tint(Theme.sub)
                            Text(bufferLabel).font(.caption).foregroundStyle(Theme.sub).lineLimit(1)
                        } else {
                            if !player.isRadio && !player.source.isEmpty {
                                let icon = sourceIcon
                                Image(systemName: icon.name)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(icon.color)
                                    .frame(width: 14)
                            }
                            Text(player.displayArtist).font(.caption).foregroundStyle(Theme.sub).lineLimit(1)
                        }
                    }
                }
                Spacer()
                GlassCluster(on: glass, spacing: 7) {
                    HStack(spacing: 7) {
                        if !showRemote { HerzAngebotKnopf() }
                        GlassSymbolButton(systemName: "hifispeaker.2.fill", active: showRemote, size: 38, symbolSize: 15) {
                            showDevices = true
                        }
                        Button {
                            if showRemote { sync.remotePlayPause() } else {
                                if !player.isPlaying { SpecialTheme.shared.celebrate(at: miniPlayCenter) }
                                player.toggle()
                            }
                        } label: {
                            Image(systemName: (showRemote ? (remote?.playing == true) : player.isPlaying) ? "pause.fill" : "play.fill")
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(glass ? Theme.text : .black)
                                .contentTransition(.symbolEffect(.replace))
                                .frame(width: 42, height: 42)
                                .glassButton(glass, shape: Circle(), fallback: .white)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.pressable)
                        .onGeometryChange(for: CGPoint.self) { CGPoint(x: $0.frame(in: .global).midX, y: $0.frame(in: .global).midY) } action: { miniPlayCenter = $0 }
                    }
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .glassSurface(glass, shape: RoundedRectangle(cornerRadius: 22), fallback: Color(hex6: 0x282828))
            .overlay(alignment: .bottomLeading) {
                GeometryReader { geo in
                    Capsule().fill(glass ? Theme.text.opacity(0.82) : Color.white)
                        .frame(width: max(0, (geo.size.width - 28) * CGFloat(progress)), height: 2)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 3)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
                .allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius: 22))
            .shadow(color: .black.opacity(glass ? 0.32 : 0.5), radius: glass ? 18 : 12, y: glass ? 8 : 4)
            .contentShape(RoundedRectangle(cornerRadius: 22))
            // Der eigene Player geht immer auf, auch wenn gerade ein anderes Gerät spielt.
            // Dort steht das andere Gerät oben mit eigenen Knöpfen. Ohne eigenen Song: Geräteauswahl.
            .onTapGesture { if player.hasContent { showPlayer = true } else { showDevices = true } }
            .onLongPressGesture(minimumDuration: 0.35) {
                guard !showRemote else { showDevices = true; return }
                showQueue = true
                Haptics.tap(.medium)
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 25)
                    .onEnded { value in
                        let dx = value.translation.width
                        let dy = value.translation.height
                        if dy < -swipeThreshold, abs(dy) > abs(dx) * 1.25 {
                            guard player.hasContent else { return }
                            showPlayer = true
                            Haptics.tap(.medium)
                            return
                        }
                        guard !showRemote, abs(dx) >= swipeThreshold, abs(dx) > abs(dy) * 1.4 else { return }
                        if dx < 0 {
                            player.next()
                        } else {
                            player.prev()
                        }
                        Haptics.tap(.medium)
                    }
            )
            .sheet(isPresented: $showDevices) { DevicePickerSheet().environmentObject(sync) }
            .sheet(isPresented: $showQueue) { MiniQueueSheet().environmentObject(player) }
        }
    }
}

struct MiniQueueSheet: View {
    @EnvironmentObject var player: PlayerController
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            QueuePage(page: .constant(1))
                .background(Theme.bg)
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Fertig") { dismiss() }.foregroundStyle(Theme.accent) } }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

// MARK: - Vollbild-Player
struct PlayerView: View {
    @Environment(\.tabRouter) private var router
    @State private var modeHint = ""
    @State private var modeHintTask: Task<Void, Never>?
    private func repeatLabel(_ m: RepeatMode) -> String {
        m == .off ? "Wiederholen aus" : (m == .all ? "Weiter abspielen" : "Song wiederholen")
    }
    /// Sagt, was der Knopf gerade geschaltet hat. Die drei Stufen sind am Symbol allein schwer zu lesen.
    private func showModeHint(_ text: String) {
        withAnimation(.easeOut(duration: 0.15)) { modeHint = text }
        modeHintTask?.cancel()
        modeHintTask = Task {
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            if !Task.isCancelled { withAnimation(.easeIn(duration: 0.2)) { modeHint = "" } }
        }
    }
    @EnvironmentObject var player: PlayerController
    @EnvironmentObject var sync: SyncManager
    @EnvironmentObject var downloads: DownloadManager
    @EnvironmentObject var clock: PlaybackClock   // Live-Position (haengt nur hier, nicht an Listen)
    @Environment(\.liquidGlass) private var glass
    @Environment(\.dismiss) private var dismiss
    @State private var scrub: Double = 0
    @State private var scrubbing = false
    @State private var page = 0
    @State private var scrollToLyrics = false
    @State private var scrolledID: String?
    @State private var hero: Color = Theme.elev
    @State private var showAddPlaylist = false
    @State private var showArtist = false
    @State private var showAlbum = false
    @State private var showSendUser = false
    @State private var showFixYT = false
    @State private var showDevices = false
    @State private var showNoise = false
    @State private var playCenter: CGPoint?
    @ObservedObject private var noise = NoiseEngine.shared
    private var syncMgr: SyncManager? { DiscoverServices.app?.sync }
    private var heroTextPanel: some View {
        RoundedRectangle(cornerRadius: 18)
            .fill(Color.black.opacity(0.48))
            .glassSurface(glass, shape: RoundedRectangle(cornerRadius: 18), fallback: Color.black.opacity(0.48))
    }

    var body: some View {
        let p = player
        ZStack {
            LinearGradient(colors: [hero.opacity(0.85), Theme.bg], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            SpecialLayer(density: 1.3, sprays: false).ignoresSafeArea()
            TabView(selection: $page) {
             GeometryReader { geo in
              ScrollViewReader { proxy in
               ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 0) {
                 VStack(spacing: 22) {
                // Obere Leiste: runter / WIEDERGABE+Titel / Menue
                HStack {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.down").font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.text)
                            .glassIconCircle(glass)
                    }
                    .accessibilityIdentifier("player.close")
                    Spacer()
                    VStack(spacing: 2) {
                        // Einfach hören: Modus und der Grund, warum dieser Song kommt
                        Text(p.laufSitzung != nil ? p.laufAnzeigeName.uppercased() : "WIEDERGABE").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.sub).tracking(1)
                        Text(p.laufGrund ?? p.displayTitle).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                    }
                    Spacer()
                    // Rechte Icon-Gruppe: auf iOS 26 verschmelzen die Glas-Kreise
                    // zu einer fluessigen Flaeche (GlassEffectContainer).
                    GlassCluster(on: glass, spacing: 6) {
                      HStack(spacing: 6) {
                        Menu {
                            Section("Sleep-Timer") {
                                Button("15 Minuten") { p.setSleep(minutes: 15) }
                                Button("30 Minuten") { p.setSleep(minutes: 30) }
                                Button("45 Minuten") { p.setSleep(minutes: 45) }
                                Button("60 Minuten") { p.setSleep(minutes: 60) }
                                Button("2 Stunden") { p.setSleep(minutes: 120) }
                                Button("3 Stunden") { p.setSleep(minutes: 180) }
                                Button("4 Stunden") { p.setSleep(minutes: 240) }
                                Button("Ende des Songs") { p.setSleepEndOfTrack() }
                            }
                            if p.sleepRemaining > 0 || p.sleepAtEnd {
                                Section {
                                    Button(role: .destructive) { p.cancelSleep() } label: { Label("Sleep-Timer aus", systemImage: "moon.zzz") }
                                }
                            }
                        } label: {
                            Image(systemName: (p.sleepRemaining > 0 || p.sleepAtEnd) ? "moon.fill" : "moon")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle((p.sleepRemaining > 0 || p.sleepAtEnd) ? Theme.accent : Theme.text)
                                .glassIconCircle(glass)
                        }
                        Button { showNoise = true } label: {
                            Image(systemName: noise.activeId != nil ? "speaker.wave.2.fill" : "speaker.wave.2")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(noise.activeId != nil ? Theme.accent : Theme.text)
                                .glassIconCircle(glass)
                        }
                        Button { showDevices = true } label: {
                            Image(systemName: "hifispeaker.2.fill")
                                .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                                .glassIconCircle(glass)
                        }
                        Menu {
                            if p.laufSitzung != nil, let t = p.current, t.uri.hasPrefix("spotify:track:") {
                                Section(p.laufAnzeigeName) {
                                    Button { Task { await p.laufFeedback("mehr") } } label: { Label("Mehr davon", systemImage: "plus.circle") }
                                    Button { Task { await p.laufFeedback("weniger") } } label: { Label("Weniger davon", systemImage: "minus.circle") }
                                    if !p.laufIstEntdecker {
                                        Button { Task { await p.laufFeedback("nie_zeit") } } label: { Label("Nie um diese Zeit", systemImage: "clock.badge.xmark") }
                                    }
                                }
                            }
                            if let t = p.current {
                                TrackMenu(track: t, onShowArtist: { goTo(t, artist: true) }, onShowAlbum: { goTo(t, artist: false) }, onAddToPlaylist: { showAddPlaylist = true }, onSendToUser: { showSendUser = true }, onFixYTMatch: { showFixYT = true }).equatable()
                            }
                        } label: {
                            Image(systemName: "ellipsis").font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.text)
                                .glassIconCircle(glass)
                        }.buttonStyle(.pressable).disabled(p.current == nil)
                      }
                    }
                }.padding(.horizontal, 4).padding(.top, 8)
                // Spielt gerade ein anderes Gerät: oben mit eigenen Knöpfen, Tippen öffnet die Geräteauswahl
                if sync.remote?.track != nil {
                    SyncBanner()
                        .contentShape(Rectangle())
                        .onTapGesture { showDevices = true }
                        .accessibilityIdentifier("player.remote")
                }
                Spacer()
                // Mit dem Banner des anderen Geräts wird das Cover kleiner, sonst ragt der Player
                // oben und unten über den Bildschirm (Kopfzeile mit Zu-Knopf war weg)
                Artwork(url: p.displayImage, size: sync.remote?.track != nil ? 190 : 300, corner: 12).shadow(radius: 24)
                    .scaleEffect(p.isPlaying ? 1 : 0.9)
                    .animation(Motion.spring, value: p.isPlaying)
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            if p.laufNeu { NeuZeichen().transition(.opacity) }
                            Text(p.displayTitle)
                                .font(.title2.bold())
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .contentTransition(.opacity)
                                .shadow(color: .black.opacity(0.85), radius: 5, y: 1)
                        }
                        .animation(.easeInOut(duration: 0.25), value: p.displayTitle)
                        Text(p.displayArtist)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.92))
                            .lineLimit(1)
                            .shadow(color: .black.opacity(0.9), radius: 5, y: 1)
                        if p.isEpisode {
                            SourceBadge(source: "podcast").padding(.top, 4)
                        } else if !p.isRadio && !p.source.isEmpty {
                            HStack(spacing: 8) {
                                SourceBadge(source: p.source, cache: p.streamCache)
                                if p.fassungMoeglich, let t = p.current {
                                    FassungKnopf(unsicher: !p.ytSicher) {
                                        Task {
                                            let r = await p.falscheFassung(t)
                                            DiscoverServices.app?.flash(r.meldung)
                                            if r.keinAnderer { showFixYT = true }
                                        }
                                    }
                                }
                                if p.vorliebenMoeglich, let t = p.current {
                                    VorliebenKnoepfe(track: t)
                                }
                            }.padding(.top, 4)
                        }
                    }
                    Spacer(minLength: 8)
                    if let t = p.current {
                        if LikeStore.canLike(t) && !p.isRadio && !p.isEpisode {
                            LikeButton(track: t)
                        }
                        if t.liveRange == nil {
                            Button { downloads.toggle(t); Haptics.tap() } label: {
                                Image(systemName: downloads.isDownloaded(t.uri) ? "arrow.down.circle.fill" : "arrow.down.circle")
                                    .font(.system(size: 24))
                                    .foregroundStyle(downloads.isDownloaded(t.uri) ? Theme.accent : Theme.text)
                            }
                        }
                        Button { player.addToQueue(t); Haptics.tap() } label: {
                            Image(systemName: "plus.circle").font(.system(size: 26)).foregroundStyle(Theme.text)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background { heroTextPanel }
                if !p.isRadio {
                    VStack(spacing: 2) {
                        Slider(value: $scrub, in: 0...max(clock.duration, 1),
                               onEditingChanged: { e in scrubbing = e; if !e { p.seek(scrub) } })
                            .tint(Theme.accent)
                            .overlay {
                                // Live-Konzert: Marken an den Songanfaengen
                                if !p.liveMarks.isEmpty {
                                    GeometryReader { g in
                                        ForEach(p.liveMarks, id: \.self) { m in
                                            Rectangle().fill(Color.white.opacity(0.75))
                                                .frame(width: 2, height: 10)
                                                .position(x: g.size.width * CGFloat(m / max(clock.duration, 1)),
                                                          y: g.size.height / 2)
                                        }
                                    }
                                    .allowsHitTesting(false)
                                }
                            }
                            .onAppear { scrub = clock.time }
                            .onChange(of: clock.time) { _, t in if !scrubbing { scrub = t } }
                        HStack {
                            Text(fmt(scrubbing ? scrub : clock.time)).font(.caption2).foregroundStyle(Theme.sub)
                            Spacer()
                            Text(fmt(clock.duration)).font(.caption2).foregroundStyle(Theme.sub)
                        }
                    }.padding(.horizontal)
                    if p.isEpisode {
                        GlassCluster(on: glass, spacing: 12) {
                        HStack(spacing: 0) {
                            GlassSymbolButton(systemName: "gobackward.10", size: 48, symbolSize: 20) { p.skip(-10) }
                                .frame(maxWidth: .infinity)
                            GlassSymbolButton(systemName: "backward.fill", size: 48, symbolSize: 20) { p.prev() }
                                .frame(maxWidth: .infinity)
                            Button { p.toggle() } label: {
                                Image(systemName: p.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 30, weight: .bold))
                                    .foregroundStyle(Theme.text)
                                    .contentTransition(.symbolEffect(.replace))
                                    .animation(Motion.quick, value: p.isPlaying)
                                    .frame(width: 78, height: 78)
                                    .glassButton(glass, shape: Circle(), fallback: Theme.accent.opacity(0.95))
                            }
                            .buttonStyle(.pressable)
                            .frame(maxWidth: .infinity)
                            GlassSymbolButton(systemName: "forward.fill", size: 48, symbolSize: 20) { p.next() }
                                .frame(maxWidth: .infinity)
                            GlassSymbolButton(systemName: "goforward.10", size: 48, symbolSize: 20) { p.skip(10) }
                                .frame(maxWidth: .infinity)
                        }.foregroundStyle(Theme.text).padding(.horizontal, 2)
                        }
                    } else {
                        GlassCluster(on: glass, spacing: 12) {
                        HStack(spacing: 0) {
                            GlassSymbolButton(systemName: "shuffle", active: p.shuffle, size: 48, symbolSize: 19) {
                                Haptics.tap()
                                p.toggleShuffle()
                                sync.forwardModes(p)
                                showModeHint(p.shuffle ? "Zufallswiedergabe an" : "Zufallswiedergabe aus")
                            }
                                .accessibilityIdentifier("player.shuffle")
                                .frame(maxWidth: .infinity)
                            GlassSymbolButton(systemName: "backward.fill", size: 52, symbolSize: 24) { p.prev() }
                                .frame(maxWidth: .infinity)
                            Button {
                                if !p.isPlaying { SpecialTheme.shared.celebrate(at: playCenter) }
                                p.toggle()
                            } label: {
                                Group {
                                    if p.isPlaying && (p.loading || p.buffering) {
                                        ProgressView().controlSize(.large).tint(glass ? Theme.text : .black)
                                    } else {
                                        Image(systemName: p.isPlaying ? "pause.fill" : "play.fill")
                                            .font(.system(size: 32, weight: .bold))
                                            .foregroundStyle(glass ? Theme.text : .black)
                                            .contentTransition(.symbolEffect(.replace))
                                            .animation(Motion.quick, value: p.isPlaying)
                                    }
                                }
                                .frame(width: 82, height: 82)
                                .glassButton(glass, shape: Circle(), fallback: Theme.accent)
                            }
                            .buttonStyle(.pressable)
                            .onGeometryChange(for: CGPoint.self) { CGPoint(x: $0.frame(in: .global).midX, y: $0.frame(in: .global).midY) } action: { playCenter = $0 }
                            .accessibilityIdentifier("player.play")
                            .accessibilityValue(p.isPlaying ? "spielt" : "angehalten")
                            .frame(maxWidth: .infinity)
                            GlassSymbolButton(systemName: "forward.fill", size: 52, symbolSize: 24) { p.next() }
                                .accessibilityIdentifier("player.next")
                                .frame(maxWidth: .infinity)
                            GlassSymbolButton(systemName: p.repeatMode == .one ? "repeat.1" : "repeat", active: p.repeatMode != .off, size: 48, symbolSize: 19) {
                                Haptics.tap()
                                p.cycleRepeat()
                                sync.forwardModes(p)
                                showModeHint(repeatLabel(p.repeatMode))
                            }
                                .accessibilityIdentifier("player.repeat")
                                .accessibilityValue(repeatLabel(p.repeatMode))
                                .frame(maxWidth: .infinity)
                        }.foregroundStyle(Theme.text).padding(.horizontal, 2)
                        }
                        .overlay(alignment: .top) {
                            if !modeHint.isEmpty {
                                Text(modeHint)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.black)
                                    .padding(.horizontal, 12).padding(.vertical, 5)
                                    .background(Theme.accent, in: Capsule())
                                    .offset(y: -30)
                                    .transition(.opacity)
                                    .allowsHitTesting(false)
                            }
                        }
                    }
                    HStack(spacing: 0) {
                        Button { scrollToLyrics = true } label: { Label("Songtext", systemImage: "quote.bubble").font(.system(size: 15, weight: .semibold)) }
                            .frame(maxWidth: .infinity)
                        AirPlayButton().frame(width: 28, height: 28)
                        Button { withAnimation { page = 1 } } label: { Label("Warteschlange", systemImage: "list.bullet").font(.system(size: 15, weight: .semibold)) }
                            .frame(maxWidth: .infinity)
                    }.foregroundStyle(Theme.sub).padding(.top, 4).padding(.horizontal, 8)
                } else {
                    HStack(spacing: 10) {
                        Image(systemName: "dot.radiowaves.left.and.right").foregroundStyle(Theme.accent)
                        Text("LIVE").font(.caption.bold()).foregroundStyle(Theme.accent)
                    }
                    Button { p.toggle() } label: {
                        Image(systemName: p.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 72)).foregroundStyle(Theme.text)
                    }
                }
                Spacer()
                 }.padding().frame(height: geo.size.height).id("player")
                 LyricsView(proxy: proxy, isVisible: scrolledID == "lyrics")
                    .frame(minHeight: geo.size.height, alignment: .top)
                    .background(Theme.bg).id("lyrics")
                }.scrollTargetLayout()
               }
               .scrollPosition(id: $scrolledID)
               .onChange(of: scrollToLyrics) { go in
                   if go { withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo("lyrics", anchor: .top) }; scrollToLyrics = false }
               }
              }
             }.tag(0)
             QueuePage(page: $page).tag(1)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
        }
        .overlay { SpecialLayer(floating: false).ignoresSafeArea() }
        .presentationDragIndicator(.hidden)
        .sheet(isPresented: $showAddPlaylist) { if let t = player.current { AddToPlaylistSheet(track: t) } }
        .sheet(isPresented: $showSendUser) { if let t = player.current { SendToUserSheet(track: t) } }
        .sheet(isPresented: $showFixYT) { if let t = player.current { YTMatchSheet(track: t) } }
        .sheet(isPresented: $showDevices) { if let s = syncMgr { DevicePickerSheet().environmentObject(s) } }
        .sheet(isPresented: $showNoise) { NoiseSheet() }
        .sheet(isPresented: $showArtist) {
            if let t = player.current, let u = t.artists?.first?.uri {
                NavigationStack { ArtistView(uri: u, name: t.artists?.first?.name ?? t.artist, image: t.image) }
                    .presentationDragIndicator(.visible)
            }
        }
        .sheet(isPresented: $showAlbum) {
            if let t = player.current, let u = t.album_uri {
                NavigationStack { TrackListView(uri: u, title: t.album ?? "Album", image: t.image, isAlbum: true) }
                    .presentationDragIndicator(.visible)
            }
        }
        .task(id: player.displayImage) { if let c = await averageColor(player.displayImage) { hero = c } }
    }
    /// In den Tabs: Player schließen und die Seite dort öffnen. Sonst wie früher als Blatt.
    private func goTo(_ t: Track, artist: Bool) {
        if let router { router.open(TrackTarget(track: t, artist: artist)) }
        else if artist { showArtist = true } else { showAlbum = true }
    }
    private func fmt(_ s: Double) -> String {
        guard s.isFinite, s >= 0 else { return "0:00" }
        return String(format: "%d:%02d", Int(s)/60, Int(s)%60)
    }
}

// MARK: - Warteschlange (seitliche Player-Seite)
struct QueuePage: View {
    @EnvironmentObject var player: PlayerController
    @Binding var page: Int
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Warteschlange").font(.system(size: 18, weight: .bold)).foregroundStyle(Theme.text)
                Spacer()
                Button { player.clearUpNext(); Haptics.tap() } label: {
                    Text("Leeren").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.accent)
                }.opacity(player.upNext.isEmpty ? 0.4 : 1).disabled(player.upNext.isEmpty)
            }.padding(.horizontal).padding(.top, 16).padding(.bottom, 8)

            List {
                if let c = player.current {
                    Section {
                        QueueRow(track: c, playing: true)
                            .trackContextMenu(c)
                            .listRowBackground(Color.clear).listRowSeparator(.hidden)
                    } header: { QueueHeader("Jetzt läuft") }
                }
                if !player.upNext.isEmpty {
                    Section {
                        ForEach(Array(player.upNext.enumerated()), id: \.element.id) { i, t in
                            QueueRow(track: t, playing: false)
                                .listRowBackground(Color.clear).listRowSeparator(.hidden)
                                .contentShape(Rectangle())
                                .onTapGesture { player.playUpNext(i) }
                                .trackContextMenu(t)
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button(role: .destructive) { player.removeUpNext(at: i) } label: {
                                        Label("Entfernen", systemImage: "trash")
                                    }
                                }
                        }
                        .onMove { src, dst in player.moveUpNext(from: src, to: dst); Haptics.tap(.medium) }
                    } header: { QueueHeader("Als Nächstes") }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }
}

struct QueueHeader: View {
    let t: String; init(_ t: String) { self.t = t }
    var body: some View {
        Text(t).font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.sub)
            .textCase(nil).padding(.vertical, 4)
    }
}

struct QueueRow: View {
    let track: Track; let playing: Bool
    var body: some View {
        HStack(spacing: 12) {
            Artwork(url: track.image, size: 48, corner: 4)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.name).font(.system(size: 16)).foregroundStyle(playing ? Theme.accent : Theme.text).lineLimit(1)
                Text(track.artist).font(.system(size: 14)).foregroundStyle(Theme.sub).lineLimit(1)
            }
            Spacer()
            Image(systemName: "line.3.horizontal").font(.system(size: 16)).foregroundStyle(Theme.mute)
        }.padding(.vertical, 4)
    }
}

// MARK: - Songtext
/// Songtext als Scroll-Sektion unter dem Player (hochwischen scrollt hin).
struct LyricsView: View {
    var proxy: ScrollViewProxy? = nil      // aeusserer Player-Scroll (fuer Auto-Scroll der synced Zeilen)
    var isVisible: Bool = false            // ist der Lyrics-Bereich gerade sichtbar?
    @EnvironmentObject var app: AppState
    @EnvironmentObject var player: PlayerController
    @EnvironmentObject var clock: PlaybackClock
    @State private var lines: [(t: Double, s: String)] = []   // synced LRC
    @State private var plain = "Lade Songtext…"
    @State private var hasSynced = false

    private var currentIndex: Int {
        guard hasSynced else { return -1 }
        var idx = -1
        for (i, l) in lines.enumerated() { if l.t <= clock.time + 0.2 { idx = i } else { break } }
        return idx
    }

    var body: some View {
        VStack(alignment: .leading, spacing: hasSynced ? 12 : 14) {
            HStack(spacing: 8) {
                Text("Songtext").font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.text)
                if hasSynced {
                    Image(systemName: "waveform").font(.system(size: 13)).foregroundStyle(Theme.accent)
                }
            }
            if hasSynced {
                ForEach(Array(lines.enumerated()), id: \.offset) { i, l in
                    if !l.s.isEmpty {
                        Text(l.s)
                            .font(.system(size: 19, weight: i == currentIndex ? .bold : .medium))
                            .foregroundStyle(i == currentIndex ? Theme.text : Theme.sub.opacity(0.55))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .id("lyricsline-\(i)")
                            .onTapGesture { player.seek(l.t) }   // antippen -> dahin springen
                    }
                }
            } else {
                Text(plain).font(.system(size: 18, weight: .medium)).foregroundStyle(Theme.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(24).padding(.bottom, 60)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .task(id: player.current?.id) { await load() }
        // Synced Lyrics: aktive Zeile ins Sichtfeld holen — beim Zeilenwechsel (folgen),
        // beim Sichtbarwerden (Songtext geoeffnet) und wenn die Lyrics fertig geladen sind.
        .onChange(of: currentIndex) { _, idx in scrollToCurrent(idx) }
        .onChange(of: isVisible) { _, vis in if vis { scrollToCurrent(currentIndex) } }
        .onChange(of: hasSynced) { _, on in if on { scrollToCurrent(currentIndex) } }
    }

    /// Aktive Zeile zentrieren — nur wenn der Lyrics-Bereich sichtbar ist, sonst
    /// wuerde das Folgen den Now-Playing-Blick wegreissen.
    private func scrollToCurrent(_ idx: Int) {
        guard isVisible, hasSynced, idx >= 0 else { return }
        withAnimation(.easeInOut(duration: 0.3)) {
            proxy?.scrollTo("lyricsline-\(idx)", anchor: .center)
        }
    }

    private func load() async {
        hasSynced = false; lines = []; plain = "Lade Songtext…"
        guard let t = player.current else { plain = "Kein Song"; return }
        // Echte Audio-Laenge der LAUFENDEN Quelle abwarten (wie die PWA) -> trifft die
        // richtig getimte LRC-Version. clock.duration wird erst gesetzt, wenn das Item
        // geladen ist; bis ~2s warten, sonst Metadaten-Laenge als Fallback.
        var dur = clock.duration
        if dur <= 1 {
            for _ in 0..<20 {
                try? await Task.sleep(nanoseconds: 100_000_000)
                if player.current?.id != t.id { return }       // Song gewechselt -> abbrechen
                if clock.duration > 1 { break }
            }
            dur = clock.duration
        }
        if dur <= 1 { dur = t.durationSec }                      // Fallback: Metadaten-Laenge
        guard let ly = try? await app.api.lyrics(title: t.name, artist: t.artist, duration: Int(dur)) else {
            plain = "Kein Songtext gefunden"; return
        }
        if let synced = ly.synced, !synced.isEmpty {
            let parsed = parseLRC(synced)
            if parsed.count > 2 { lines = parsed; hasSynced = true; return }
        }
        plain = (ly.lyrics?.isEmpty == false) ? ly.lyrics! :
                (ly.instrumental == true ? "Instrumental" : "Kein Songtext gefunden")
    }

    /// LRC parsen: [mm:ss.xx] Text  (mehrere Stamps pro Zeile moeglich).
    private func parseLRC(_ lrc: String) -> [(t: Double, s: String)] {
        var out: [(Double, String)] = []
        for raw in lrc.split(separator: "\n") {
            var rest = String(raw)
            var stamps: [Double] = []
            while rest.hasPrefix("[") {
                guard let close = rest.firstIndex(of: "]") else { break }
                let tag = String(rest[rest.index(after: rest.startIndex)..<close])
                rest = String(rest[rest.index(after: close)...])
                let parts = tag.split(separator: ":")
                if parts.count == 2, let m = Double(parts[0]), let s = Double(parts[1]) {
                    stamps.append(m * 60 + s)
                }
            }
            let txt = rest.trimmingCharacters(in: .whitespaces)
            for st in stamps { out.append((st, txt)) }
        }
        return out.sorted { $0.0 < $1.0 }.map { (t: $0.0, s: $0.1) }
    }
}

struct LyricsSheet: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var player: PlayerController
    @State private var text = "Lade Songtext…"
    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            ScrollView {
                Text(text).font(.system(size: 17, weight: .medium)).foregroundStyle(Theme.text)
                    .frame(maxWidth: .infinity, alignment: .leading).padding()
            }.scrollContentBackground(.hidden)
        }
        .presentationDetents([.large])
        .task {
            guard let t = player.current else { text = "Kein Song"; return }
            if let ly = try? await app.api.lyrics(title: t.name, artist: t.artist, duration: Int(t.durationSec)) {
                text = (ly.lyrics?.isEmpty == false) ? (ly.lyrics ?? "") :
                       (ly.instrumental == true ? "Instrumental" : "Kein Songtext gefunden")
            } else { text = "Kein Songtext gefunden" }
        }
    }
}

// MARK: - Mehr davon / Weniger davon (AUFTRAG 5.6)
/// Zwei kleine Knöpfe neben dem Quellen-Symbol, nur bei Songs aus Entdecken-Mixen und Empfehlungen.
/// Je Profil am Server; steuert Entdecken, Richtungs-Mixe und „Nur Unbekanntes“ (auch im Web).
/// Weniger überspringt den Song, nochmal tippen nimmt zurück.
struct VorliebenKnoepfe: View {
    let track: Track
    @EnvironmentObject var app: AppState
    @State private var stand = 0
    @State private var laedt = false

    var body: some View {
        HStack(spacing: 6) {
            knopf("plus", aktiv: stand > 0, farbe: Theme.accent, label: "Mehr davon") { setzen("mehr") }
            knopf("minus", aktiv: stand < 0, farbe: Color(hex6: 0xE85D75), label: "Weniger davon") { setzen("weniger") }
        }
        .task(id: track.uri) {
            stand = 0
            stand = (await app.api.vorliebe(uri: track.uri, artist: track.artist))?.song ?? 0
        }
    }

    private func knopf(_ bild: String, aktiv: Bool, farbe: Color, label: String, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Image(systemName: bild)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(aktiv ? Color.black : Theme.sub)
                .frame(width: 26, height: 26)
                .background(aktiv ? farbe : Theme.input)
                .clipShape(Circle())
                .contentShape(Circle().inset(by: -8))
        }
        .buttonStyle(.plain).disabled(laedt)
        .accessibilityLabel(label)
        .accessibilityValue(aktiv ? "an" : "aus")
    }

    private func setzen(_ aktion: String) {
        let wert = aktion == "mehr" ? 1 : -1
        let ziel = stand == wert ? "neutral" : aktion
        let t = track
        laedt = true
        Task {
            let r = await app.api.vorliebeSetzen(uri: t.uri, artist: t.artist, name: t.name, aktion: ziel)
            await MainActor.run {
                laedt = false
                guard let r else { app.flash("Konnte nicht gespeichert werden"); return }
                stand = r.song
                let wer = t.artist.split(separator: ",").first.map { String($0).trimmingCharacters(in: .whitespaces) } ?? t.artist
                switch ziel {
                case "neutral": app.flash("Zurückgenommen")
                case "mehr": app.flash("Mehr davon: \(wer) kommt öfter in deinen Entdecken-Mixen")
                default:
                    app.flash("Weniger davon: Song kommt nicht wieder" + (r.kuenstler <= -2 ? ", \(wer) auch nicht" : ""))
                    if app.player.current?.uri == t.uri { app.player.next() }
                }
            }
        }
    }
}

// MARK: - Quellen-Pille (woher kommt der Stream)
/// „Falsche Fassung“ im Player (AUFTRAG 4.2): kleiner runder Knopf neben dem Quellen-Symbol,
/// orange mit Fragezeichen, wenn die Zuordnung unsicher ist (wie im Web).
struct FassungKnopf: View {
    let unsicher: Bool
    let action: () -> Void
    var body: some View {
        Button { Haptics.tap(); action() } label: {
            Image(systemName: unsicher ? "questionmark" : "arrow.left.arrow.right")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(unsicher ? Color.black : Theme.sub)
                .frame(width: 26, height: 26)
                .background(unsicher ? Color(hex6: 0xFFB340) : Theme.input)
                .clipShape(Circle())
                .contentShape(Circle().inset(by: -8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(unsicher ? "Unsichere Zuordnung, andere Fassung spielen" : "Falsche Fassung, andere spielen")
    }
}

/// Grünes „N“ vor dem Titel im Player (wie Spotifys „E“ für explizit): Einfach hören hat diesen Song als
/// neu für dich dazugenommen. Gleiche Farben wie `.neu-n` am PC.
struct NeuZeichen: View {
    var groesse: CGFloat = 20          // 20 im großen Player, 15 in der Leiste unten (wie am PC)
    var body: some View {
        Text("N")
            .font(.system(size: groesse * 0.65, weight: .heavy))
            .foregroundStyle(Color(red: 0.016, green: 0.075, blue: 0.039))
            .frame(width: groesse, height: groesse)
            .background(Color(red: 0.114, green: 0.725, blue: 0.329))
            .clipShape(RoundedRectangle(cornerRadius: groesse / 4, style: .continuous))
            .accessibilityLabel("Neu für dich")
    }
}

struct SourceBadge: View {
    let source: String
    var cache: String = ""
    var body: some View {
        // Quelle = Label + Punktfarbe. Nur Navidrome ist gruen; YouTube ist immer rot,
        // auch wenn lokal gecacht — der Cache-Zustand steckt im "C" rechts daneben.
        let label: String
        let color: Color
        switch source {
        case "youtube":   label = "YouTube";    color = Color(hex6: 0xFF3B30)
        case "navidrome": label = "Bibliothek"; color = Theme.accent
        case "podcast":   label = "Podcast";    color = Theme.sub
        case "offline":   label = "Offline";    color = Color(hex6: 0x4A90E2)
        default:          label = source.capitalized; color = Theme.sub
        }
        // C-Indikator wie im Web: gruen = Navidrome (Mediathek), orange = YouTube
        // temporaer gecacht (Link oder File), rot = live gestreamt (nichts gecacht).
        let isStream = (source == "youtube" || source == "navidrome")
        let cColor: Color
        if source == "navidrome" { cColor = Theme.accent }
        else if cache == "file" || cache == "url" { cColor = Color(hex6: 0xFF9F28) }
        else { cColor = Color(hex6: 0xFF3B30) }
        return HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(label).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.sub)
            if isStream {
                Text("C").font(.system(size: 10, weight: .heavy)).foregroundStyle(cColor)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(Theme.input).clipShape(Capsule())
    }
}

// MARK: - Cover
/// Bilder fertig dekodiert und auf Anzeigegroesse verkleinert im Hintergrund vorbereiten.
/// Sonst dekodiert iOS das volle 640px-Cover beim ersten Zeichnen im Main-Thread, und das
/// Scrollen stockt. Die Dateien liegen zusaetzlich im Plattencache (kein Neuladen nach Start).
final class ImageLoader {
    static let shared = ImageLoader()
    private let cache = NSCache<NSString, UIImage>()
    private let session: URLSession
    init() {
        cache.countLimit = 600
        cache.totalCostLimit = 150 * 1024 * 1024
        let cfg = URLSessionConfiguration.default
        cfg.urlCache = URLCache(memoryCapacity: 8 * 1024 * 1024,
                                diskCapacity: 250 * 1024 * 1024,
                                diskPath: "covers")
        // Spotifys Bildserver bleiben bei vielen Anfragen ab und zu 5 bis 20 s haengen.
        // Mit dem Standard von 60 s blieben solche Cover lange leer.
        cfg.timeoutIntervalForRequest = 10
        session = URLSession(configuration: cfg)
    }
    private func key(_ url: URL, _ pixels: Int) -> NSString { "\(pixels)|\(url.absoluteString)" as NSString }
    func cached(_ url: URL, pixels: Int) -> UIImage? { cache.object(forKey: key(url, pixels)) }
    /// Drei Versuche mit kurzer Pause. Ein 4xx kommt nicht wieder, da hilft kein zweiter Versuch.
    func load(_ url: URL, pixels: Int) async -> UIImage? {
        if let c = cached(url, pixels: pixels) { return c }
        for attempt in 0..<3 {
            if Task.isCancelled { return nil }
            if attempt > 0 { try? await Task.sleep(nanoseconds: UInt64(attempt) * 1_200_000_000) }
            guard let (d, resp) = try? await session.data(from: url) else { continue }
            if let code = (resp as? HTTPURLResponse)?.statusCode, (400..<500).contains(code) { return nil }
            let img = await Task.detached(priority: .userInitiated) {
                ImageLoader.decode(d, pixels: pixels)
            }.value
            guard let img, let cg = img.cgImage else { continue }
            cache.setObject(img, forKey: key(url, pixels), cost: cg.bytesPerRow * cg.height)
            return img
        }
        return nil
    }
    private static func decode(_ data: Data, pixels: Int) -> UIImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData,
                                                    [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }
}

struct Artwork: View {
    let url: String?
    var size: CGFloat = 48
    var corner: CGFloat = 6
    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?
    private var resolved: URL? {
        guard let s = url, !s.isEmpty else { return nil }
        if s.hasPrefix("http") {
            // Spotify liefert 64, 300 und 640 Pixel: Listen brauchen die grosse Fassung nicht
            let thumb = size <= 100 ? s.replacingOccurrences(of: "ab67616d0000b273", with: "ab67616d00001e02") : s
            return URL(string: thumb)
        }
        return URL(string: ImageBase.url + (s.hasPrefix("/") ? s : "/" + s))
    }
    private var pixels: Int { Int((size * displayScale).rounded(.up)) }
    var body: some View {
        // Aus dem Cache schon im ersten Durchlauf zeigen: sonst blitzt beim Scrollen der Platzhalter
        let shown = resolved.flatMap { ImageLoader.shared.cached($0, pixels: pixels) } ?? image
        Group {
            if let shown {
                Image(uiImage: shown).resizable().scaledToFill()
                    .id(ObjectIdentifier(shown)).transition(.opacity)
            } else {
                RoundedRectangle(cornerRadius: corner)
                    .fill(LinearGradient(colors: [Color(hex6: 0x303030), Theme.card], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(Image(systemName: "music.note")
                        .font(.system(size: size * 0.36, weight: .semibold)).foregroundStyle(Theme.mute))
            }
        }
        .frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: corner))
        .task(id: resolved) {
            guard let u = resolved else { image = nil; return }
            if let c = ImageLoader.shared.cached(u, pixels: pixels) { image = c; return }
            // Das alte Bild bleibt stehen, bis das neue da ist. So blendet der Player von Cover zu Cover.
            let img = await ImageLoader.shared.load(u, pixels: pixels)
            guard !Task.isCancelled, u == resolved else { return }
            withAnimation(.easeOut(duration: 0.22)) { image = img }
        }
    }
}


// MARK: - Reihenfolge ändern (Ziehen und Ablegen, Wunsch von Max 26.11.2026)
/// Die Songs der Playlist mit den Ziehgriffen von iOS. Jede Verschiebung wird sofort gespeichert
/// (/api/playlist/move, nacheinander); lehnt der Server ab, springt die Liste zurück und ein Hinweis erscheint.
struct PlaylistSortierenSheet: View {
    let uri: String
    let title: String
    @Binding var tracks: [Track]
    @EnvironmentObject var app: AppState
    @EnvironmentObject var player: PlayerController
    @Environment(\.dismiss) private var dismiss
    @State private var fehler: String?
    @State private var kette: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            List {
                ForEach(tracks) { t in
                    HStack(spacing: 12) {
                        Artwork(url: t.image, size: 44, corner: 4)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t.name).font(.system(size: 16)).foregroundStyle(Theme.text).lineLimit(1)
                            Text(t.artist).font(.system(size: 14)).foregroundStyle(Theme.sub).lineLimit(1)
                        }
                    }
                    .listRowBackground(Theme.bg)
                    .accessibilityElement(children: .combine)
                }
                .onMove(perform: verschieben)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Theme.bg)
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Reihenfolge ändern")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }.accessibilityIdentifier("sortieren.fertig")
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let f = fehler {
                    Text(f).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(Color.red.opacity(0.85), in: Capsule())
                        .padding(.bottom, 8)
                        .onTapGesture { fehler = nil }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func verschieben(_ src: IndexSet, _ dst: Int) {
        guard src.count == 1, let von = src.first, tracks.indices.contains(von) else { return }
        let alt = tracks
        var neu = tracks
        neu.move(fromOffsets: src, toOffset: dst)
        let pos = dst > von ? dst - 1 : dst
        guard pos != von else { return }
        let song = alt[von]
        let vor = neu.dropFirst(pos + 1).prefix(5).map(\.uri)
        let vorIdx: Int? = pos + 1 < neu.count ? alt.firstIndex(where: { $0.id == neu[pos + 1].id }) : nil
        tracks = neu
        player.playlistUmsortiert(uri: uri, tracks: neu)
        Haptics.tap(.medium)
        let vorher = kette
        kette = Task {
            await vorher?.value
            let err = await app.api.movePlaylistTrack(playlistUri: uri, trackUri: song.uri, von: von,
                                                      vor: Array(vor), vorIdx: vorIdx)
            guard let err else { return }
            if tracks.map(\.id) == neu.map(\.id) {
                tracks = alt
                player.playlistUmsortiert(uri: uri, tracks: alt)
            }
            fehler = "Verschieben ging nicht: " + err
        }
    }
}
