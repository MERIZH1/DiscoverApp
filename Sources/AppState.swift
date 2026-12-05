import Foundation
import SwiftUI

/// Globaler App-Zustand: Server-Adresse, gewaehltes Profil, API + Player.
@MainActor
final class AppState: ObservableObject {
    @AppStorage("serverURL") var serverURL: String = ""
    @AppStorage("profileId") var profileId: String = ""
    @AppStorage("savedServers") private var savedServersRaw: String = ""

    /// Gespeicherte Server-Adressen (Mehr-Server-Verwaltung).
    var savedServers: [String] {
        savedServersRaw.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }
    private func rememberServer(_ url: String) {
        var list = savedServers.filter { $0 != url }
        list.insert(url, at: 0)
        savedServersRaw = list.prefix(8).joined(separator: "\n")
    }

    @Published var api: APIClient
    @Published var player: PlayerController
    @Published var downloads: DownloadManager
    @Published var profile: Profile?
    @Published var connected = false
    @Published var allProfiles: [Profile] = []   // fuer "An Nutzer senden"
    @Published var playlists: [Playlist] = []     // zentraler Cache -> Add-to-Playlist-Sheet ist nie leer

    /// Globaler Toast (Erfolg/Fehler von Aktionen) -> kein stilles Scheitern mehr.
    @Published var toast = ""
    private var toastSeq = 0
    /// Aus beliebigem Kontext aufrufbar (fire-and-forget), landet immer auf dem MainActor.
    nonisolated func flash(_ msg: String) {
        Task { @MainActor in
            self.toast = msg
            self.toastSeq += 1
            let mySeq = self.toastSeq
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if self.toastSeq == mySeq { self.toast = "" }
        }
    }

    /// Liquid-Glass-Design (iOS 26) — nur in der App umschaltbar.
    /// Standard: AN (wenn nie gesetzt) -> die App sieht ab Werk nach iOS 26 aus.
    /// Auf iOS < 26 faellt jede Glass-Flaeche eh automatisch auf solide Farbe zurueck.
    @Published var liquidGlass: Bool = (UserDefaults.standard.object(forKey: "liquidGlass") as? Bool) ?? true {
        didSet { UserDefaults.standard.set(liquidGlass, forKey: "liquidGlass") }
    }

    let sync: SyncManager

    init() {
        let a = APIClient(baseURL: UserDefaults.standard.string(forKey: "serverURL") ?? "")
        a.profileId = UserDefaults.standard.string(forKey: "profileId")   // fuer Siri-Start vor restore()
        self.api = a
        let p = PlayerController(api: a)
        let dl = DownloadManager(api: a)
        p.downloads = dl
        self.player = p
        self.downloads = dl
        self.sync = SyncManager(api: a, player: p)
    }

    /// Server setzen + verbinden (laedt Profile zur Validierung).
    func connect(server: String) async -> String? {
        let url = normalize(server)
        api.baseURL = url
        do {
            allProfiles = (try? await api.profiles()) ?? []
            serverURL = url
            rememberServer(url)
            connected = true
            return nil
        } catch {
            connected = false
            return error.localizedDescription
        }
    }

    // MARK: - Cache (profil-spezifisch, persistent)
    private func cacheKey(_ name: String) -> String { "cache_\(name)_\(profileId)" }
    func cacheGet<T: Decodable>(_ name: String, _ type: T.Type) -> T? {
        guard let d = UserDefaults.standard.data(forKey: cacheKey(name)) else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
    }
    func cacheSet<T: Encodable>(_ name: String, _ value: T) {
        if let d = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(d, forKey: cacheKey(name))
        }
    }

    /// Auf einen gespeicherten Server wechseln (lädt neu, Profil neu waehlen).
    func switchServer(_ url: String) async {
        player.pause()
        profile = nil
        _ = await connect(server: url)
    }

    func selectProfile(_ p: Profile) {
        profile = p
        profileId = p.id
        api.profileId = p.id
        player.profileScope = p.id
        cacheSet("lastProfile", p)   // fuer Offline-Start
        player.restoreLast()   // letzten Song in den Mini-Player laden
        sync.start()   // Cross-Device-Sync starten
        Task { await self.loadPlaylists() }   // Playlists vorladen -> Add-to-Playlist-Sheet ist nie leer
        let api = self.api
        AppLogo.meldung = { info in Task { await api.bgLog("logo", info) } }
        Task { await self.syncAppLogo() }
    }

    /// App-Logo und „Nur Unbekanntes“ des Profils vom Server übernehmen (in PWA oder Programm geändert → gilt auch hier).
    func syncAppLogo() async {
        guard let s = try? await api.settings() else { return }
        UserDefaults.standard.set(s.recs_unbekannt ?? false, forKey: "recsUnbekannt")
        // Übergänge (6.2) gelten je Profil. Einmalig: Hatte dieses Gerät schon Crossfade an und der Server
        // kennt nichts, zieht die Einstellung des Geräts auf den Server um.
        if var u = s.uebergang {
            let d = UserDefaults.standard
            var n = s.blende_sek ?? 0
            if !d.bool(forKey: "uebergangUmgezogen") {
                d.set(true, forKey: "uebergangUmgezogen")
                let alt = d.integer(forKey: "crossfadeSeconds")
                if u == "aus", alt > 0 {
                    await api.saveSettings(["uebergang": "blende", "blende_sek": alt])
                    u = "blende"; n = alt
                }
            }
            if player.uebergang != u { player.uebergang = u }
            if n > 0, player.crossfadeSeconds != n { player.crossfadeSeconds = n }
        }
        guard let id = s.app_logo else { return }
        AppLogo.apply(id)
    }

    /// Playlists zentral holen + cachen. Ueberschreibt den Cache nur bei ERFOLG
    /// (nicht-leer), damit ein fehlgeschlagener/leerer Abruf die Liste nicht platt macht.
    private var plLoadedAt: Date = .distantPast
    private var plHealthy = false

    func loadPlaylists() async {
        guard let pls = try? await api.playlists(), !pls.isEmpty else { return }
        // Waehrend eines Spotify-Ausfalls liefert der Server NUR die lokalen
        // Eintraege (YT-Playlists, YouTube-Funde). Eine bestehende, deutlich
        // groessere Liste damit NICHT ueberschreiben — sonst steht die App
        // bis zum Neustart auf der Kurzliste.
        if playlists.count > 20 && pls.count < 10 {
            plHealthy = false          // beim naechsten Vordergrund erneut versuchen
            return
        }
        playlists  = pls
        plLoadedAt = Date()
        plHealthy  = pls.count > 5
    }

    /// Beim Zurueckkehren in den Vordergrund die Bibliothek auffrischen, wenn sie
    /// alt ist oder der letzte Ladeversuch verdaechtig kurz ausfiel.
    func refreshPlaylistsIfStale() {
        guard profile != nil else { return }
        if Date().timeIntervalSince(plLoadedAt) > 300 || !plHealthy {
            Task { await loadPlaylists() }
        }
    }

    /// Profil im laufenden Betrieb wechseln (Account-Menue).
    func switchProfile(_ p: Profile) {
        player.pause()
        selectProfile(p)
    }

    /// Zurueck zur Profilauswahl.
    func clearProfile() {
        player.pause()
        profile = nil
    }

    /// Server-Adresse aendern (zurueck zum Setup-Screen).
    func changeServer() {
        player.pause()
        profile = nil
        connected = false
    }

    /// Beim Start: gespeicherten Server/Profil wiederherstellen.
    func restore() async {
        guard !serverURL.isEmpty else { return }
        api.baseURL = serverURL
        do {
            let profs = try await api.profiles()
            allProfiles = profs
            connected = true
            if let p = profs.first(where: { $0.id == profileId }) {
                selectProfile(p)
            }
        } catch {
            // Offline: mit gecachtem Profil trotzdem in die App (Downloads abspielbar)
            if let cached = cacheGet("lastProfile", Profile.self) {
                connected = true
                selectProfile(cached)
            } else {
                connected = false
            }
        }
    }

    private func normalize(_ s: String) -> String {
        var u = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if !u.hasPrefix("http://") && !u.hasPrefix("https://") { u = "http://" + u }
        while u.hasSuffix("/") { u.removeLast() }
        return u
    }
}
