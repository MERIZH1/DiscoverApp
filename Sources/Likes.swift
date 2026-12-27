import SwiftUI

/// Herz im Player: legt den laufenden Song in die Lieblingssongs des Profils
/// (= Spotify-Lieblingssongs), genau wie in der PWA und im Programm.
/// Der Status je Song wird pro Profil gemerkt und nur einmal beim Server erfragt.
/// Songs ohne Spotify-URI (lokal, YouTube-Fund) ordnet der Server über die Suche zu.
@MainActor
final class LikeStore: ObservableObject {
    static let shared = LikeStore()

    @Published private var known: [String: Bool] = [:]   // "profil|spotify:track:…" -> geliked
    @Published private var busy: Set<String> = []
    private var resolved: [String: String] = [:]         // "profil|Track.id" -> gefundene Spotify-URI
    private var asking: Set<String> = []

    private var pid: String { DiscoverServices.app?.profileId ?? "" }

    /// Livestreams, Konzert-Ausschnitte, Radio und Podcast-Folgen lassen sich nicht liken.
    static func canLike(_ t: Track?) -> Bool {
        guard let t, !t.name.isEmpty, t.name != "?" else { return false }
        if t.istDjSet { return true }
        guard t.liveRange == nil else { return false }
        let u = t.uri
        return !(u.hasPrefix("ytlive:") || u.hasPrefix("livestream:") || u.hasPrefix("radio")
                 || u.hasPrefix("spotify:episode:"))
    }

    private func spotifyURI(_ t: Track) -> String? {
        t.uri.hasPrefix("spotify:track:") || t.istDjSet ? t.uri : resolved[pid + "|" + t.id]
    }

    /// Stand für diesen Song schon vom Server bekannt (sonst zeigt isLiked vorläufig „nein“)
    func isKnown(_ t: Track?) -> Bool {
        guard let t, let u = spotifyURI(t) else { return false }
        return known[pid + "|" + u] != nil
    }

    func isLiked(_ t: Track?) -> Bool {
        guard let t, let u = spotifyURI(t) else { return false }
        return known[pid + "|" + u] ?? false
    }

    /// Einmal pro Song und Profil nachfragen, danach gilt der gemerkte Stand.
    func refresh(_ t: Track?) async {
        guard let t, Self.canLike(t), let u = spotifyURI(t), let api = DiscoverServices.app?.api else { return }
        let key = pid + "|" + u
        guard known[key] == nil, !asking.contains(key) else { return }
        asking.insert(key)
        defer { asking.remove(key) }
        if let m = await api.likedCheck([u]), let v = m[u], !busy.contains(key) { known[key] = v }
    }

    func toggle(_ t: Track) async {
        guard Self.canLike(t), let app = DiscoverServices.app else { return }
        let p = pid
        let job = p + "|" + t.id
        guard !busy.contains(job) else { return }
        let want = !isLiked(t)
        let before = spotifyURI(t)
        busy.insert(job)
        if let u = before { known[p + "|" + u] = want }   // sofort zeigen, Server bestätigt
        let res = await app.api.setLiked(t, liked: want)
        busy.remove(job)
        if let uri = res.uri {
            if !t.uri.hasPrefix("spotify:track:") { resolved[p + "|" + t.id] = uri }
            known[p + "|" + uri] = want
            app.flash(want ? "Zu Lieblingssongs hinzugefügt ✓" : "Aus Lieblingssongs entfernt")
            app.player.setHerz(t, an: want)
        } else {
            if let u = before { known[p + "|" + u] = !want }
            app.flash(res.error ?? "Liken fehlgeschlagen")
        }
    }
}

/// Herz im Mini-Player: erscheint nur, wenn ein neuer Song zu 60 % gehört und noch nicht geliked ist, und pulsiert.
/// Nach dem Tippen bleibt es gefüllt stehen, bis der Song wechselt.
struct HerzAngebotKnopf: View {
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var clock: PlaybackClock
    @ObservedObject private var likes = LikeStore.shared
    @State private var gelikt: String?
    @State private var center: CGPoint?

    var body: some View {
        let t = player.current
        let jetzt = t.map { gelikt == $0.id && likes.isLiked($0) } ?? false
        Group {
            if let t, jetzt || player.herzAngebot(zeit: clock.time, dauer: clock.duration) {
                Button {
                    Haptics.tap()
                    if !jetzt { SpecialTheme.shared.celebrate(at: center); gelikt = t.id }
                    Task { await likes.toggle(t) }
                } label: {
                    Image(systemName: jetzt ? "heart.fill" : "heart")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                        .contentTransition(.symbolEffect(.replace))
                        .symbolEffect(.breathe, isActive: !jetzt)
                        .frame(width: 38, height: 38)
                        .contentShape(Circle())
                }
                .buttonStyle(.pressable)
                .accessibilityLabel(jetzt ? "Aus Lieblingssongs entfernen" : "Neuer Song: zu Lieblingssongs hinzufügen")
                .accessibilityIdentifier("mini.herz")
                .onGeometryChange(for: CGPoint.self) { CGPoint(x: $0.frame(in: .global).midX, y: $0.frame(in: .global).midY) } action: { center = $0 }
                .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.3), value: player.herzAngebot(zeit: clock.time, dauer: clock.duration))
        .task(id: t?.id) { if player.laufNeu, let t { await likes.refresh(t) } }
    }
}

/// Das Herz neben dem Songtitel im großen Player.
struct LikeButton: View {
    let track: Track
    @ObservedObject private var likes = LikeStore.shared
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var clock: PlaybackClock
    @State private var center: CGPoint?

    var body: some View {
        let liked = likes.isLiked(track)
        let puls = !liked && player.current?.id == track.id && player.herzAngebot(zeit: clock.time, dauer: clock.duration)
        Button {
            Haptics.tap()
            if !liked { SpecialTheme.shared.celebrate(at: center) }
            Task { await likes.toggle(track) }
        } label: {
            Image(systemName: liked ? "heart.fill" : "heart")
                .font(.system(size: 24))
                .foregroundStyle(liked || puls ? Theme.accent : Theme.text)
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, value: liked)
                .symbolEffect(.breathe, isActive: puls)
        }
        .accessibilityLabel(liked ? "Aus Lieblingssongs entfernen" : "Zu Lieblingssongs hinzufügen")
        .onGeometryChange(for: CGPoint.self) { CGPoint(x: $0.frame(in: .global).midX, y: $0.frame(in: .global).midY) } action: { center = $0 }
        .accessibilityIdentifier("player.like")
        .task(id: track.id) { await likes.refresh(track) }
    }
}
