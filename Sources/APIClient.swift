import Foundation

enum APIError: LocalizedError {
    case badURL, badResponse, http(Int), notConnected
    var errorDescription: String? {
        switch self {
        case .badURL: return "Ungültige Server-Adresse"
        case .badResponse: return "Ungültige Antwort"
        case .http(let c): return "Server-Fehler (\(c))"
        case .notConnected: return "Spotify nicht verbunden"
        }
    }
}

/// Spricht das Discover-Backend an (gleiche /api/*-Endpoints wie die PWA).
/// Profil via X-Profile-Id-Header.
/// Globale Server-Basis, damit Artwork relative Bild-URLs aufloesen kann.
enum ImageBase {
    static var url = ""
    static func normalize(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        while t.hasSuffix("/") { t.removeLast() }
        return t
    }
}

@MainActor
final class APIClient: ObservableObject {
    @Published var baseURL: String { didSet { ImageBase.url = ImageBase.normalize(baseURL) } }
    var profileId: String?
    private let session: URLSession
    private let warteSession: URLSession

    init(baseURL: String = "") {
        self.baseURL = baseURL
        ImageBase.url = ImageBase.normalize(baseURL)
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 30
        cfg.waitsForConnectivity = false   // offline sofort scheitern statt endlos warten
        self.session = URLSession(configuration: cfg)
        let lang = URLSessionConfiguration.default
        lang.timeoutIntervalForResource = 90   // die wartende Sync-Anfrage läuft bis 50 s, sonst wäre nach 30 s Schluss
        lang.waitsForConnectivity = false
        self.warteSession = URLSession(configuration: lang)
    }

    private var base: String {
        var s = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    /// Server-relative URL (z.B. "/api/navi/stream/..") absolut machen -> fuer AVPlayer.
    func absoluteURL(_ relative: String) -> URL? {
        if relative.hasPrefix("http") { return URL(string: relative) }
        return URL(string: base + relative)
    }

    // encodeURIComponent-Aequivalent (Spotify-URIs mit ':' korrekt kodieren)
    private func enc(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_.~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    /// Ein Abruf mit EINEM Wiederholversuch bei vorruebergehenden Fehlern.
    /// Ohne das hinterlaesst ein kurzer Netz-Hickup (WLAN-Wechsel, App-Resume,
    /// kurz ueberlasteter Server) eine leere Seite, die sich erst nach einem
    /// App-Neustart wieder fuellt — genau das Symptom bei Playlists/Kuenstlern.
    /// NUR bei GET: ein POST koennte sonst doppelt schreiben.
    private func data(_ path: String, method: String = "GET", json: [String: Any]? = nil) async throws -> Data {
        do {
            return try await dataOnce(path, method: method, json: json)
        } catch {
            guard method == "GET", Self.isTransient(error) else { throw error }
            try? await Task.sleep(nanoseconds: 800_000_000)
            return try await dataOnce(path, method: method, json: json)
        }
    }

    /// Lohnt sich ein zweiter Versuch? Netzfehler und 5xx ja — 401/4xx nein.
    private static func isTransient(_ e: Error) -> Bool {
        if let api = e as? APIError {
            if case .http(let code) = api { return code >= 500 }
            if case .badResponse = api { return true }
            return false
        }
        return (e as NSError).domain == NSURLErrorDomain
    }

    /// Spur des laufenden Songs (seit 19.12.2026 abends): der Player sieht jede Anfrage und schreibt mit, was den
    /// laufenden Song betrifft (Herz, Playlist, Künstlerseite …). Pfad, Methode, Körper als Text.
    var spurHook: ((String, String, String) -> Void)?

    private func dataOnce(_ path: String, method: String = "GET", json: [String: Any]? = nil) async throws -> Data {
        guard let url = URL(string: base + path) else { throw APIError.badURL }
        var req = URLRequest(url: url)
        req.httpMethod = method
        if let pid = profileId { req.setValue(pid, forHTTPHeaderField: "X-Profile-Id") }
        if let json = json {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: json)
        }
        if let h = spurHook, !path.hasPrefix("/api/yt/stats/") {
            h(path, method, req.httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? "")
        }
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw APIError.badResponse }
        if http.statusCode == 401 { throw APIError.notConnected }
        guard (200..<300).contains(http.statusCode) else { throw APIError.http(http.statusCode) }
        return data
    }

    private func get<T: Decodable>(_ path: String) async throws -> T {
        let d = try await data(path)
        return try JSONDecoder().decode(T.self, from: d)
    }

    func bgLog(_ ev: String, _ info: String) async {
        _ = try? await data("/api/bglog", method: "POST", json: ["ev": ev, "info": info])
    }

    /// Qualität messen: Zeit bis zum ersten Ton, Songs ohne Ton, Wiedergabefehler (Seite „Probleme“ für Admins).
    func postQualitaet(_ events: [[String: Any]]) async {
        guard !events.isEmpty else { return }
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        _ = try? await data("/api/qualitaet", method: "POST", json: [
            "client": "app", "version": v, "events": events,
            "device_id": UserDefaults.standard.string(forKey: "syncDeviceID") ?? ""])
    }

    // MARK: - Admin-Konsole
    func systemStatus() async -> SystemStatus? {
        try? await get("/api/status")
    }
    /// Verfuegbare App-Versionen (aktuell + Rollback-Historie) vom Signier-Server.
    /// Mehrgeraete-Signierung: jede signierte IPA bekommt einen "DiscoverOTASlot"
    /// (Info.plist, von der Signier-Pipeline gesetzt). iPhone #2 (Slot 2) zieht damit
    /// seine EIGENE, mit dem 2. Cert signierte IPA. Ohne Marker = Slot 1 (Standard).
    func appVersions() async throws -> AppVersionsResponse {
        let slot = (Bundle.main.object(forInfoDictionaryKey: "DiscoverOTASlot") as? String) ?? ""
        let path = slot.isEmpty ? "/api/app/versions" : "/api/app/versions?slot=\(slot)"
        return try await get(path)
    }
    /// Pollt das OTA-Install-Signal: hat der iOS-Install-Daemon die IPA gezogen
    /// (= "Installieren" getippt)? Genutzt, um die App danach per suspend() in den
    /// Hintergrund (Homescreen) zu schicken.
    func installSignal() async -> InstallSignal? {
        let r: InstallSignal? = try? await get("/api/app/install-started")
        return r
    }
    /// Server-Ausfaelle (id = down-Zeitstempel) nach `since` -> fuer "war offline von X bis Y".
    func outages(since: Int) async -> [Outage] {
        let r: OutagesResponse? = try? await get("/api/outages?since=\(since)")
        return r?.outages ?? []
    }
    /// Hintergrund-Sound-Dateien (static/ambient/, Auto-Discovery).
    func ambientSounds() async -> [AmbientSound] {
        let r: AmbientResponse? = try? await get("/api/ambient")
        return r?.sounds ?? []
    }
    func statusLog(limit: Int = 40) async -> [StatusLogItem] {
        let r: StatusLogResponse? = try? await get("/api/status-log?limit=\(limit)")
        return r?.items ?? []
    }
    func refreshCookies() async -> Bool {
        guard let d = try? await data("/api/admin/cookie-refresh", method: "POST"),
              let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return false }
        return (obj["ok"] as? Bool) ?? false
    }
    /// Admin: einen Docker-Container neustarten (Whitelist serverseitig).
    func adminRestart(service: String) async -> Bool {
        guard let d = try? await data("/api/admin/restart", method: "POST", json: ["service": service]),
              let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return false }
        return (obj["ok"] as? Bool) ?? false
    }
    /// Admin: interne Caches leeren.
    func adminClearCache() async -> Bool {
        guard let d = try? await data("/api/admin/clear-cache", method: "POST"),
              let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return false }
        return (obj["ok"] as? Bool) ?? false
    }
    /// Admin: YouTube-Playlist als globale "Schlafen"-Playlist hinzufuegen/auflisten/loeschen.
    func addSleepPlaylist(url: String, name: String) async -> AddSleepResponse {
        guard let d = try? await data("/api/admin/sleep-playlist", method: "POST", json: ["url": url, "name": name]),
              let r = try? JSONDecoder().decode(AddSleepResponse.self, from: d) else {
            return AddSleepResponse(ok: false, name: nil, count: nil, error: "Netzwerk-/Serverfehler")
        }
        return r
    }
    func sleepPlaylists() async -> [SleepPlaylist] {
        guard let d = try? await data("/api/admin/sleep-playlists"),
              let r = try? JSONDecoder().decode(SleepPlaylistsResponse.self, from: d) else { return [] }
        return r.playlists
    }
    @discardableResult
    func deleteSleepPlaylist(lid: String) async -> Bool {
        guard let d = try? await data("/api/admin/sleep-playlist/delete", method: "POST", json: ["lid": lid]),
              let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return false }
        return (obj["ok"] as? Bool) ?? false
    }
    /// Admin: einzelne Caches gezielt leeren (playlists|pllist|home|recs).
    @discardableResult func adminClearCache(which: [String]) async -> Bool {
        guard let d = try? await data("/api/admin/clear-cache", method: "POST", json: ["which": which]),
              let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return false }
        return (obj["ok"] as? Bool) ?? false
    }
    /// Konsole: Klartext-Server-Logs.
    func adminLogs() async -> [LogItem] {
        guard let d = try? await data("/api/admin/logs"),
              let r = try? JSONDecoder().decode(LogsResponse.self, from: d) else { return [] }
        return r.items
    }
    /// Konsole: alle abonnierten Playlists synchronisieren. Gibt Anzahl zurueck.
    @discardableResult func adminSyncAll() async -> Int {
        guard let d = try? await data("/api/admin/sync-all", method: "POST"),
              let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return -1 }
        return (o["count"] as? Int) ?? -1
    }
    func adminResources() async -> [ContainerStat] {
        guard let d = try? await data("/api/admin/resources"),
              let r = try? JSONDecoder().decode(ResourcesResponse.self, from: d) else { return [] }
        return r.containers
    }
    func adminStats() async -> [String: Int] {
        guard let d = try? await data("/api/admin/stats"),
              let r = try? JSONDecoder().decode(StatsResponse.self, from: d) else { return [:] }
        return r.stats
    }
    func adminTokens() async -> [TokenInfo] {
        guard let d = try? await data("/api/admin/tokens"),
              let r = try? JSONDecoder().decode(TokensResponse.self, from: d) else { return [] }
        return r.tokens
    }
    func adminDisk() async -> [DiskInfo] {
        guard let d = try? await data("/api/admin/disk"),
              let r = try? JSONDecoder().decode(DiskResponse.self, from: d) else { return [] }
        return r.disks
    }
    func smartCacheConfig() async -> SmartCacheConfig? {
        guard let d = try? await data("/api/admin/smart-cache-config") else { return nil }
        return try? JSONDecoder().decode(SmartCacheConfig.self, from: d)
    }
    @discardableResult func setSmartCacheConfig(_ c: SmartCacheConfig) async -> Bool {
        let body: [String: Any] = ["enabled": c.enabled, "min_listened_sec": c.min_listened_sec,
                                   "min_listened_pct": c.min_listened_pct, "min_play_count": c.min_play_count]
        return (try? await data("/api/admin/smart-cache-config", method: "POST", json: body)) != nil
    }
    func serverConfig() async -> ServerConfig? {
        guard let d = try? await data("/api/admin/server-config") else { return nil }
        return try? JSONDecoder().decode(ServerConfig.self, from: d)
    }
    @discardableResult func createProfile(name: String) async -> Bool {
        (try? await data("/api/profiles", method: "POST", json: ["name": name])) != nil
    }
    @discardableResult func deleteProfile(_ pid: String) async -> Bool {
        (try? await data("/api/profiles/\(enc(pid))", method: "DELETE")) != nil
    }
    @discardableResult func setProfileAdmin(_ pid: String, _ admin: Bool) async -> Bool {
        (try? await data("/api/profiles/\(enc(pid))", method: "PUT", json: ["is_admin": admin])) != nil
    }
    /// Leichter Health-Check.
    func ping() async -> Bool {
        guard let url = URL(string: base + "/api/ping") else { return false }
        var req = URLRequest(url: url); req.timeoutInterval = 4
        guard let (_, resp) = try? await session.data(for: req),
              let h = resp as? HTTPURLResponse, h.statusCode == 200 else { return false }
        return true
    }
    /// Wartet bis der Server nach einem Neustart wieder antwortet. true = wieder oben.
    func waitUntilUp(timeoutSec: Int = 40) async -> Bool {
        try? await Task.sleep(nanoseconds: 2_000_000_000)   // alten Server erst runterfahren lassen
        let deadline = Date().addingTimeInterval(TimeInterval(timeoutSec))
        while Date() < deadline {
            if await ping() { return true }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
        }
        return false
    }

    // MARK: - Cross-Device-Sync (/api/sync/*)
    func syncPushState(_ snapshot: [String: Any]) async {
        _ = try? await data("/api/sync/state", method: "POST", json: snapshot)
    }
    func syncGetState() async -> RemoteState? {
        guard let d = try? await data("/api/sync/state") else { return nil }
        return (try? JSONDecoder().decode(SyncStateResponse.self, from: d))?.state
    }
    func syncSendCommand(_ cmd: String, value: Any? = nil, target: String?, fromID: String) async {
        var body: [String: Any] = ["cmd": cmd, "from_device_id": fromID]
        if let value { body["value"] = value }
        if let target { body["target_device_id"] = target }
        _ = try? await data("/api/sync/command", method: "POST", json: body)
    }
    /// Song an ein anderes Profil schicken (landet dort als "Als Nächstes" — auch in der PWA).
    func pushToProfile(_ targetID: String, track: Track) async -> Bool {
        let body: [String: Any] = ["name": track.name, "artist": track.artist,
                                   "uri": track.uri, "image": track.image ?? ""]
        guard let d = try? await data("/api/profiles/\(enc(targetID))/queue/push", method: "POST", json: body),
              let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return false }
        return (obj["ok"] as? Bool) ?? false
    }
    func syncGetCommands(deviceID: String, name: String = "") async -> [[String: Any]] {
        guard let d = try? await data("/api/sync/commands?device_id=\(enc(deviceID))&name=\(enc(name))"),
              let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
              let cmds = obj["commands"] as? [[String: Any]] else { return [] }
        return cmds
    }

    struct SyncWaitResult {
        let commands: [[String: Any]]
        let state: RemoteState?
        /// false: Der Server hatte keinen Warteplatz frei und hat sofort geantwortet.
        let wait: Bool
        /// Der Server schreibt den Stand im Hintergrund selbst fort (ab 22.12.2026).
        let herz: Bool
    }
    /// Wartet bis zu 12 s auf Befehle oder einen neuen Stand eines anderen Geräts.
    /// `since` ist updated_at des zuletzt gesehenen Stands. nil bei Netzfehler.
    /// `hinten`: App nicht sichtbar. Dann wartet die Anfrage 50 statt 12 s, und nur Befehle beenden sie früher.
    func syncWait(deviceID: String, name: String, since: Double, hinten: Bool) async -> SyncWaitResult? {
        let sek = hinten ? 50 : 12
        let path = "/api/sync/wait?device_id=\(enc(deviceID))&name=\(enc(name))&since=\(Int64(since))&timeout=\(sek)&einer=1"
            + (hinten ? "&hinten=1" : "")
        guard let url = URL(string: base + path) else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = Double(sek) + 13   // die Sitzung bricht sonst nach 15 s Stille ab
        if let pid = profileId { req.setValue(pid, forHTTPHeaderField: "X-Profile-Id") }
        guard let res = try? await warteSession.data(for: req),
              (res.1 as? HTTPURLResponse)?.statusCode == 200,
              let obj = (try? JSONSerialization.jsonObject(with: res.0)) as? [String: Any] else { return nil }
        var state: RemoteState?
        if let raw = obj["state"] as? [String: Any], let sd = try? JSONSerialization.data(withJSONObject: raw) {
            state = try? JSONDecoder().decode(RemoteState.self, from: sd)
        }
        return SyncWaitResult(commands: obj["commands"] as? [[String: Any]] ?? [],
                              state: state, wait: obj["wait"] as? Bool ?? false, herz: obj["herz"] as? Bool ?? false)
    }

    /// Gerät umbenennen. Leerer Name = Standardname.
    func syncRenameDevice(_ id: String, name: String) async {
        _ = try? await data("/api/sync/device-name", method: "POST", json: ["device_id": id, "name": name])
    }

    /// Aktive Geraete des Profils (fuer "Wiedergabe-Gerät wechseln").
    func syncDevices() async -> [SyncDevice] {
        guard let d = try? await data("/api/sync/devices"),
              let r = try? JSONDecoder().decode(SyncDevicesResponse.self, from: d) else { return [] }
        return r.devices
    }

    // MARK: - Endpoints
    func profiles() async throws -> [Profile] {
        let r: ProfilesResponse = try await get("/api/profiles")
        return r.profiles
    }

    /// Eine Seite der Playlists (paged=1).
    func playlistsPage(offset: Int, limit: Int = 50) async throws -> PlaylistsPage {
        try await get("/api/playlists?paged=1&limit=\(limit)&offset=\(offset)")
    }
    /// Alle Playlists paginiert holen — sonst bricht die Liste nach ~50 ab.
    func playlists() async throws -> [Playlist] {
        var all: [Playlist] = []
        var offset = 0
        for i in 0..<40 {   // Sicherheitsdeckel: max 2000
            do {
                let page = try await playlistsPage(offset: offset)
                all.append(contentsOf: page.items)
                if !(page.has_more ?? false) || page.items.isEmpty { break }
                offset = page.next_offset ?? (offset + page.items.count)
            } catch {
                if i == 0 { throw error }   // erste Seite fehlgeschlagen -> Caller behaelt Cache
                break
            }
        }
        return all
    }

    func home() async throws -> HomeResponse {
        try await get("/api/home")
    }

    /// Song-Radios (separater Endpoint) als Playlist-Eintraege fuer die Bibliothek.
    func radioPlaylists() async -> [Playlist] {
        guard let d = try? await data("/api/radio-playlists"),
              let r = try? JSONDecoder().decode(RadioPlaylistsResponse.self, from: d) else { return [] }
        return r.items.map { it in
            let uri = (it.id?.isEmpty == false) ? "radio-id:" + it.id! : "radio-name:" + it.name
            return Playlist(uri: uri, name: it.name, image: it.image)
        }
    }

    private func postOK(_ path: String, _ json: [String: Any]? = nil) async -> Bool {
        guard let d = try? await data(path, method: "POST", json: json),
              let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return false }
        return (o["ok"] as? Bool) ?? false
    }
    /// YT-Cache eines Tracks vergessen -> naechste Wiedergabe sucht neu.
    @discardableResult func forgetYtCache(_ uri: String) async -> Bool {
        await postOK("/api/yt/forget", ["spotify_uri": uri])
    }
    /// Navidrome-Album als eigene lokale Playlist speichern.
    @discardableResult func saveAlbumAsPlaylist(_ uri: String) async -> Bool {
        await postOK("/api/playlist/save-album", ["uri": uri])
    }
    /// Radio loeschen (per ID wenn moeglich, sonst Name).
    @discardableResult func deleteRadio(uri: String, name: String) async -> Bool {
        let body: [String: Any] = uri.hasPrefix("radio-id:")
            ? ["radio_id": String(uri.dropFirst(9))] : ["radio_name": name]
        return await postOK("/api/radio/delete", body)
    }
    /// Radio als Spotify-Playlist speichern.
    @discardableResult func saveRadioAsPlaylist(name: String) async -> Bool {
        await postOK("/api/radio/save-as-playlist", ["radio_name": name])
    }
    /// Einzelne Playlist sofort synchronisieren.
    @discardableResult func syncPlaylistNow(_ uri: String) async -> Bool {
        await postOK("/api/sync-playlist/\(enc(uri))", nil)
    }

    /// Spotify-Share-Link aufloesen (Track/Playlist/Album/Artist).
    func spotifyResolve(_ url: String) async -> SpotifyResolve? {
        guard let d = try? await data("/api/spotify/resolve?url=\(enc(url))") else { return nil }
        return try? JSONDecoder().decode(SpotifyResolve.self, from: d)
    }

    func playlistTracks(_ uri: String, check: Bool = false, force: Bool = false) async throws -> PlaylistTracksResponse {
        // Radio-Playlists liegen an eigenen Endpoints (wie in der PWA)
        if uri.hasPrefix("radio-name:") {
            return try await get("/api/radio-playlist/by-name/\(enc(String(uri.dropFirst(11))))")
        }
        if uri.hasPrefix("radio-id:") {
            return try await get("/api/radio-playlist/by-id/\(enc(String(uri.dropFirst(9))))")
        }
        if uri.hasPrefix("radio:") {
            return try await get("/api/radio-playlist/\(enc(String(uri.dropFirst(6))))")
        }
        var q = "?client=ios" + (check ? "&check=1" : "")
        if force { q += "&force=1" }   // Cache umgehen (Pull-to-Refresh)
        return try await get("/api/playlist/\(enc(uri))\(q)")
    }

    func albumTracks(_ uri: String) async throws -> PlaylistTracksResponse {
        try await get("/api/album/\(enc(uri))")
    }

    func artist(_ uri: String) async throws -> ArtistResponse {
        try await get("/api/artist/\(enc(uri))")
    }

    /// YouTube-VideoId fuer einen Track (fuer "YouTube-Link teilen").
    func ytVideoId(for track: Track) async -> String? {
        let body: [String: Any] = ["spotify_uri": track.uri, "name": track.name,
                                   "artist": track.artist, "duration_ms": track.duration_ms ?? 0]
        guard let d = try? await data("/api/yt/lookup", method: "POST", json: body),
              let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return nil }
        return obj["videoId"] as? String
    }

    /// Vorladen wie PWA: Tracks zu YT matchen (/api/yt/bulk-lookup) + erste
    /// Stream-URLs vorwaermen (/api/yt/prewarm). Macht den 1. Klick instant.
    func prewarmPlaylist(_ tracks: [Track]) async {
        let payload = tracks.prefix(30)
            .filter { $0.uri.hasPrefix("spotify:track:") }
            .map { t -> [String: Any] in
                ["spotify_uri": t.uri, "name": t.name, "artist": t.artist,
                 "album": t.album ?? "", "duration_ms": t.duration_ms ?? 0]
            }
        guard !payload.isEmpty,
              let d = try? await data("/api/yt/bulk-lookup", method: "POST", json: ["tracks": payload]),
              let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
              let results = obj["results"] as? [[String: Any]] else { return }
        let videoIds = results.prefix(3).compactMap { $0["videoId"] as? String }
        if !videoIds.isEmpty {
            _ = try? await data("/api/yt/prewarm", method: "POST", json: ["videoIds": Array(videoIds)])
        }
    }

    func warmupTracks(_ tracks: [Track], current: Track? = nil) async {
        var arr: [[String: Any]] = []
        if let current {
            arr.append([
                "priority": 0, "uri": current.uri, "name": current.name, "artist": current.artist,
                "album": current.album ?? "", "duration_ms": current.duration_ms ?? 0,
                "image": current.image ?? "", "navidromeId": current.navidromeId ?? "",
            ])
        }
        for (i, t) in tracks.prefix(8).enumerated() {
            arr.append([
                "priority": i + 1, "uri": t.uri, "name": t.name, "artist": t.artist,
                "album": t.album ?? "", "duration_ms": t.duration_ms ?? 0,
                "image": t.image ?? "", "navidromeId": t.navidromeId ?? "",
            ])
        }
        guard !arr.isEmpty else { return }
        _ = try? await data("/api/warmup", method: "POST", json: ["client": "ios", "tracks": arr])
    }

    /// "Discover": Empfehlungen basierend auf einer Playlist/einem Album.
    /// skip = bereits gezeigte Track-IDs (fuer "Mehr laden").
    /// unbekannt: „Nur Unbekanntes“ (nil = Einstellung des Profils, die der Server selbst anwendet).
    func recommendations(_ uri: String, n: Int = 15, skip: [String] = [], nocache: Bool = false,
                         unbekannt: Bool? = nil) async throws -> [Track] {
        let s = skip.isEmpty ? "" : "&skip=" + skip.joined(separator: ",")
        let nc = nocache ? "&nocache=1" : ""
        let u = unbekannt.map { $0 ? "&unbekannt=1" : "&unbekannt=0" } ?? ""
        return try await get("/api/recommendations/\(enc(uri))?n=\(n)\(s)\(nc)\(u)")
    }

    /// Podcast: Episoden einer Show.
    func podcast(_ showURI: String) async throws -> PodcastResponse {
        try await get("/api/podcast/\(enc(showURI))")
    }

    /// Mehrere Tracks auf einmal hinzufuegen (Mehrfachauswahl). Gibt Anzahl erfolgreich zurueck.
    @discardableResult func addTracks(playlistURI: String, tracks: [Track]) async -> Int {
        let arr = tracks.map { t -> [String: Any] in
            ["track_uri": t.uri, "title": t.name, "artist": t.artist, "image": t.image ?? "",
             "duration_ms": t.duration_ms ?? 0, "album": t.album ?? "", "album_uri": t.album_uri ?? "",
             "navidromeId": t.navidromeId ?? ""]
        }
        guard let d = try? await data("/api/add-tracks", method: "POST", json: ["playlist_uri": playlistURI, "tracks": arr]),
              let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return 0 }
        return (o["added"] as? Int) ?? 0
    }
    /// Empfehlung in die Playlist hinzufuegen, der Server speichert sie parallel von YouTube.
    func addTrack(playlistURI: String, track: Track, playlistName: String) async -> Bool {
        let body: [String: Any] = [
            "playlist_uri": playlistURI,
            "track_uri": track.uri,
            "download": true,
            "playlist_name": playlistName,
            "title": track.name, "artist": track.artist,
            "image": track.image ?? "",
            "duration_ms": track.duration_ms ?? 0,
            "album": track.album ?? "",
            "album_uri": track.album_uri ?? "",
            "navidromeId": track.navidromeId ?? "",
        ]
        guard let d = try? await data("/api/add-track", method: "POST", json: body),
              let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return false }
        return (obj["ok"] as? Bool) ?? false
    }

    /// Sonderdesign für besondere Tage (Special.swift). nil bei Netzfehler, leer wenn keins gilt.
    func special() async -> SpecialResponse? {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        guard let d = try? await data("/api/special?client=ios&v=\(enc(v))") else { return nil }
        return try? JSONDecoder().decode(SpecialResponse.self, from: d)
    }

    /// Nachricht, Einblendung oder Sprachaufnahme wurde gezeigt -> der Server meldet sie nicht nochmal.
    func specialSeen(_ what: String) async {
        _ = try? await data("/api/special/seen", method: "POST", json: ["what": what])
    }

    // MARK: Liked Songs (Herz im Player)
    /// Welche Songs liegen in den Liked Songs? Nur spotify:track-URIs, nil bei Fehler.
    func likedCheck(_ uris: [String]) async -> [String: Bool]? {
        let list = uris.filter { $0.hasPrefix("spotify:track:") || $0.hasPrefix("ytlive:dj-set-") }
        guard !list.isEmpty else { return [:] }
        guard let d = try? await data("/api/liked/check?uris=\(enc(list.joined(separator: ",")))"),
              let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
              let m = o["liked"] as? [String: Any] else { return nil }
        return m.compactMapValues { $0 as? Bool }
    }

    /// Song liken (liked=true) oder entfernen. Liefert die Spotify-URI, unter der er liegt,
    /// oder den Fehlertext des Servers (z.B. „Song bei Spotify nicht gefunden“).
    func setLiked(_ t: Track, liked: Bool) async -> (uri: String?, error: String?) {
        guard let url = URL(string: base + "/api/liked") else { return (nil, APIError.badURL.errorDescription) }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 20
        if let pid = profileId { req.setValue(pid, forHTTPHeaderField: "X-Profile-Id") }
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "uri": t.uri, "liked": liked, "name": t.name, "artist": t.artist,
            "artists": (t.artists ?? []).map { ["name": $0.name, "uri": $0.uri ?? ""] },
            "album": t.album ?? "", "album_uri": t.album_uri ?? "",
            "image": t.image ?? "", "duration_ms": t.duration_ms ?? 0,
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        do {
            let (d, resp) = try await session.data(for: req)
            let o = ((try? JSONSerialization.jsonObject(with: d)) as? [String: Any]) ?? [:]
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if (200..<300).contains(code), (o["ok"] as? Bool) == true, let u = o["uri"] as? String {
                return (u, nil)
            }
            return (nil, (o["error"] as? String) ?? "Server-Fehler (\(code))")
        } catch {
            return (nil, "Keine Verbindung zum Server")
        }
    }


    func youtubeOAuthStatus() async -> YouTubeOAuthStatus? {
        try? await get("/api/youtube/oauth/status")
    }
    func youtubeOAuthStart() async -> String? {
        guard let d = try? await data("/api/youtube/oauth/start"),
              let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return nil }
        return obj["auth_url"] as? String
    }
    func exportPlaylistToYouTube(uri: String, name: String, publicList: Bool = false) async -> YouTubePlaylistExportResponse? {
        let body: [String: Any] = ["uri": uri, "name": name, "public": publicList]
        guard let d = try? await data("/api/playlist/export-youtube", method: "POST", json: body) else { return nil }
        return try? JSONDecoder().decode(YouTubePlaylistExportResponse.self, from: d)
    }

    /// Neue (leere) Spotify-Playlist anlegen -> uri.
    func createPlaylist(name: String) async -> String? {
        guard let d = try? await data("/api/playlist/create", method: "POST", json: ["name": name]),
              let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
              (obj["ok"] as? Bool) == true else { return nil }
        return obj["uri"] as? String
    }

    /// Playlist als ECHTE eigene Kopie anlegen: neue Playlist + alle Songs (Spotify + Discover).
    /// Gibt (uri, anzahl) zurueck.
    func copyPlaylist(sourceURI: String, name: String) async -> (uri: String, count: Int)? {
        guard let newURI = await createPlaylist(name: name) else { return nil }
        guard let resp = try? await playlistTracks(sourceURI) else { return (newURI, 0) }
        for t in resp.tracks where !t.uri.isEmpty {
            _ = await addTrack(playlistURI: newURI, track: t, playlistName: name)
        }
        return (newURI, resp.tracks.count)
    }

    func search(_ query: String) async throws -> SearchResponse {
        try await get("/api/search?q=\(enc(query))")
    }

    /// Abschnitt „Auf YouTube“ unter den Songs: weitere Fassungen (Remix, Live, Akustik …).
    /// Leer, wenn die Suche nicht nach einem Song aussieht (z. B. nur Künstlername).
    /// `oben`: So viele Treffer gehören ganz oben in „Songs“ (Spotify kennt den Song nicht, YouTube hat ihn genau).
    func searchYouTube(_ query: String) async -> (tracks: [Track], arten: [String], oben: Int) {
        struct R: Decodable { let zeigen: Bool?; let tracks: [Track]? }
        struct A: Decodable { struct Art: Decodable { let art: String?; let voll: Bool? }; let tracks: [Art]?; let direkt: Bool? }
        guard let d = try? await data("/api/search/youtube?q=" + enc(query)),
              let r = try? JSONDecoder().decode(R.self, from: d), r.zeigen == true,
              let ts = r.tracks, !ts.isEmpty else { return ([], [], 0) }
        let zusatz = try? JSONDecoder().decode(A.self, from: d)
        let a = zusatz?.tracks ?? []
        let oben = zusatz?.direkt == true ? min(ts.count, a.prefix(2).prefix { $0.voll == true }.count) : 0
        return (ts, ts.indices.map { $0 < a.count ? a[$0].art ?? "Video" : "Video" }, oben)
    }

    func lyrics(title: String, artist: String, duration: Int) async throws -> Lyrics {
        try await get("/api/lyrics?title=\(enc(title))&artist=\(enc(artist))&duration=\(duration)")
    }

    func radioFavorites() async throws -> [RadioStation] {
        let r: RadioFavoritesResponse = try await get("/api/radio-livestream/favorites")
        return r.items
    }
    /// Radiosender suchen (radio-browser.info).
    func radioSearch(_ q: String) async -> [RadioStation] {
        guard let d = try? await data("/api/radio-livestream/search?q=\(enc(q))"),
              let r = try? JSONDecoder().decode(RadioFavoritesResponse.self, from: d) else { return [] }
        return r.items
    }
    /// Sender zu den Favoriten hinzufuegen.
    func addRadioFavorite(_ st: RadioStation) async -> Bool {
        let body: [String: Any] = ["id": st.id, "name": st.name, "url": st.url,
                                   "favicon": st.favicon ?? "", "country": st.country ?? ""]
        guard let d = try? await data("/api/radio-livestream/favorites", method: "POST", json: body),
              let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return false }
        return (obj["ok"] as? Bool) ?? false
    }

    /// Liefert die spielbare (server-relative) URL fuer einen Track.
    func streamURL(for track: Track) async throws -> StreamURLResponse {
        var body: [String: Any] = [
            "spotify_uri": track.uri,
            "name": track.name,
            "artist": track.artist,
            "album": track.album ?? "",
            "image": track.image ?? "",
            "duration": Int(track.durationSec),
        ]
        if let nid = track.navidromeId, !nid.isEmpty { body["navidromeId"] = nid }   // lokal -> direkt Navidrome
        let d = try await data("/api/stream-url", method: "POST", json: body)
        let r = try JSONDecoder().decode(StreamURLResponse.self, from: d)
        PegelMerker.shared.merken(track.uri, r)      // auch beim Vorpuffern und Offline-Laden
        return r
    }

    /// Lautheit eines Songs, den der Server noch nicht kennt: Er fragt YouTube und antwortet nach höchstens 1,8 s.
    /// Hier ist nach 2,5 s Schluss, ohne zweiten Versuch: Der Start wartet darauf.
    func pegelHolen(uri: String, videoId: String) async {
        struct R: Decodable { let lufs: Double?; let gain: Double? }
        guard videoId.count == 11, let url = URL(string: base + "/api/loudness/\(enc(videoId))?warte=1") else { return }
        var req = URLRequest(url: url, timeoutInterval: 2.5)
        if let pid = profileId { req.setValue(pid, forHTTPHeaderField: "X-Profile-Id") }
        guard let (d, _) = try? await URLSession.shared.data(for: req),
              let r = try? JSONDecoder().decode(R.self, from: d) else { return }
        PegelMerker.shared.merken(uri, gain: r.gain, lufs: r.lufs)
    }

    // MARK: - YouTube-Match (Match fixen / andere Version)
    func ytLookup(_ t: Track) async -> [YTCandidate] {
        let body: [String: Any] = ["spotify_uri": t.uri, "name": t.name,
                                   "artist": t.artist, "album": t.album ?? ""]
        guard let d = try? await data("/api/yt/lookup", method: "POST", json: body),
              let r = try? JSONDecoder().decode(YTCandidatesResponse.self, from: d) else { return [] }
        return r.candidates ?? []
    }
    /// Stand der Zuordnung einer Playlist; offene Songs ordnet der Server im Hintergrund zu (AUFTRAG 4.7).
    func zuordnung(_ tracks: [Track]) async -> ZuordnungStand? {
        let liste: [[String: Any]] = tracks.filter { !$0.uri.isEmpty }.map { t in
            ["uri": t.uri, "name": t.name, "artist": t.artist, "album": t.album ?? "",
             "duration_ms": t.duration_ms ?? 0,
             "lokal": t.downloaded == true || t.isLocal || t.uri.hasPrefix("upload:")]
        }
        guard !liste.isEmpty,
              let d = try? await data("/api/yt/zuordnung", method: "POST", json: ["tracks": liste]) else { return nil }
        return try? JSONDecoder().decode(ZuordnungStand.self, from: d)
    }
    /// Alles fürs Fenster „Match von Hand fixen“: ohne q/link die Suche wie beim Abspielen,
    /// mit q eine eigene Suche, mit link genau dieses Video.
    func ytFixKandidaten(_ t: Track, q: String? = nil, link: String? = nil) async -> YTFixResponse? {
        var body: [String: Any] = ["spotify_uri": t.uri, "name": t.name, "artist": t.artist,
                                   "album": t.album ?? "", "duration": Int(t.durationSec)]
        if let q, !q.isEmpty { body["q"] = q }
        if let link, !link.isEmpty { body["link"] = link }
        guard let d = try? await data("/api/yt/fix-kandidaten", method: "POST", json: body) else { return nil }
        return try? JSONDecoder().decode(YTFixResponse.self, from: d)
    }
    func ytSearch(_ query: String, uri: String?, manual: Bool = false) async -> [YTCandidate] {
        var path = "/api/yt/search?q=" + enc(query)
        if manual { path += "&manual=1" }
        if let uri, !uri.isEmpty { path += "&spotify_uri=" + enc(uri) }
        guard let d = try? await data(path),
              let r = try? JSONDecoder().decode(YTSearchResponse.self, from: d) else { return [] }
        return r.results ?? []
    }
    /// Autofix: das bisherige Video kommt auf die Negativliste des Songs, es wird ein anderes gesucht.
    /// → (geklappt, Meldung des Servers bei Misserfolg, z. B. „Kein anderer Treffer …“)
    func ytAutoFix(_ t: Track) async -> (ok: Bool, fehler: String?, keinAnderer: Bool) {
        let body: [String: Any] = ["spotify_uri": t.uri, "name": t.name,
                                   "artist": t.artist, "album": t.album ?? "",
                                   "duration": Int(t.durationSec)]
        guard let d = try? await data("/api/yt/autofix", method: "POST", json: body),
              let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return (false, nil, false) }
        return ((obj["ok"] as? Bool) ?? false, obj["error"] as? String, (obj["kein_anderer"] as? Bool) ?? false)
    }
    /// „Falsche Fassung“: laufendes Video ablehnen, Server wählt die nächstbeste Fassung desselben Songs.
    func ytFalscheFassung(_ t: Track, currentVideoId: String) async -> (ok: Bool, titel: String, fehler: String?, keinAnderer: Bool) {
        let body: [String: Any] = ["spotify_uri": t.uri, "name": t.name, "artist": t.artist,
                                   "album": t.album ?? "", "duration": Int(t.durationSec),
                                   "current_video_id": currentVideoId]
        guard let d = try? await data("/api/yt/falsche-fassung", method: "POST", json: body),
              let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return (false, "", nil, false) }
        let titel = [(obj["title"] as? String) ?? "", (obj["kanal"] as? String) ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        return ((obj["ok"] as? Bool) ?? false, titel, obj["error"] as? String, (obj["kein_anderer"] as? Bool) ?? false)
    }
    @discardableResult
    func ytOverride(uri: String, videoId: String) async -> Bool {
        let body: [String: Any] = ["spotify_uri": uri, "videoId": videoId]
        guard let d = try? await data("/api/yt/override", method: "POST", json: body),
              let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return false }
        return (obj["ok"] as? Bool) ?? false
    }
    /// YouTube-Link als „YouTube-Fund" hinzufuegen (eigene Playlist) -> Track zurueck.
    func ytAddFind(url: String) async -> Track? {
        let body: [String: Any] = ["url": url]
        guard let d = try? await data("/api/yt/finds/add", method: "POST", json: body),
              let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
              (obj["ok"] as? Bool) == true,
              let tdict = obj["track"] as? [String: Any],
              let td = try? JSONSerialization.data(withJSONObject: tdict),
              let track = try? JSONDecoder().decode(Track.self, from: td) else { return nil }
        return track
    }

    /// Ganze Playlist aus der Bibliothek loeschen (spclient-Weg).
    func deletePlaylist(uri: String) async -> Bool {
        let body: [String: Any] = ["uri": uri]
        guard let d = try? await data("/api/playlist/delete", method: "POST", json: body),
              let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return false }
        return (obj["ok"] as? Bool) ?? false
    }

    /// Playlist-Link importieren. Spotify -> der Bibliothek folgen,
    /// YouTube/YT-Music -> als eigene lokale Playlist ablegen.
    func importPlaylist(url: String) async -> ImportResult? {
        let body: [String: Any] = ["url": url]
        guard let d = try? await data("/api/playlist/import", method: "POST", json: body) else { return nil }
        return try? JSONDecoder().decode(ImportResult.self, from: d)
    }

    /// YouTube-Song (YouTube-Funde oder Playlist-Song) umbenennen.
    func renameYtFind(uri: String, name: String, artist: String) async -> Bool {
        let body: [String: Any] = ["uri": uri, "name": name, "artist": artist]
        guard let d = try? await data("/api/yt/finds/rename", method: "POST", json: body),
              let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return false }
        return (obj["ok"] as? Bool) ?? false
    }

    /// Track aus einer Playlist entfernen. Spotify-Playlist -> /api/remove-track,
    /// YouTube-Funde (yt:finds) -> /api/yt/finds/remove.
    func removeFromPlaylist(playlistUri: String, trackUri: String) async -> Bool {
        let path: String
        let body: [String: Any]
        if playlistUri == "yt:finds" {
            path = "/api/yt/finds/remove"; body = ["uri": trackUri]
        } else {
            path = "/api/remove-track"; body = ["playlist_uri": playlistUri, "track_uri": trackUri]
        }
        guard let d = try? await data(path, method: "POST", json: body),
              let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return false }
        return (obj["ok"] as? Bool) ?? false
    }

    /// Song in einer Playlist verschieben (Ziehen und Ablegen). `vor`: die URIs der nächsten Songs in der neuen
    /// Reihenfolge (leer = ans Ende), `vorIdx`: Index des direkten Nachfolgers vorher. nil = gespeichert, sonst Fehlertext.
    func movePlaylistTrack(playlistUri: String, trackUri: String, von: Int, vor: [String], vorIdx: Int?) async -> String? {
        guard let url = URL(string: base + "/api/playlist/move") else { return "Verschieben ging nicht" }
        var body: [String: Any] = ["playlist_uri": playlistUri, "track_uri": trackUri, "von": von, "vor": vor]
        if let v = vorIdx { body["vor_idx"] = v }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        if let pid = profileId { req.setValue(pid, forHTTPHeaderField: "X-Profile-Id") }
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let r = try? await session.data(for: req) else { return "Keine Verbindung zum Server" }
        let (d, resp) = r
        let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
        if (o?["ok"] as? Bool) == true { return nil }
        return (o?["error"] as? String) ?? "Verschieben ging nicht (\((resp as? HTTPURLResponse)?.statusCode ?? 0))"
    }

    /// „Mehr davon / Weniger davon“ (AUFTRAG 5.6): Stand für einen Song lesen bzw. setzen
    /// (aktion: mehr | weniger | neutral). → (Song −1/0/1, Künstler −3…3) oder nil bei Fehler.
    func vorliebe(uri: String, artist: String) async -> (song: Int, kuenstler: Int)? {
        let q = "uri=\(enc(uri))&artist=\(enc(artist))"
        guard let d = try? await data("/api/entdecken/feedback?\(q)"),
              let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return nil }
        return ((o["song"] as? Int) ?? 0, (o["kuenstler"] as? Int) ?? 0)
    }
    func vorliebeSetzen(uri: String, artist: String, name: String, aktion: String) async -> (song: Int, kuenstler: Int)? {
        guard let d = try? await data("/api/entdecken/feedback", method: "POST",
                                      json: ["uri": uri, "artist": artist, "name": name, "aktion": aktion]),
              let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
              (o["ok"] as? Bool) == true else { return nil }
        return ((o["song"] as? Int) ?? 0, (o["kuenstler"] as? Int) ?? 0)
    }

    /// Übergang A → B nach der Einstellung des Profils (AUFTRAG 6.2). nil bei Fehler; plan nil = Schnitt.
    func uebergang(a: String, b: String) async -> (art: String, plan: PlayerController.UebergangPlan?)? {
        guard let d = try? await data("/api/uebergang?a=\(enc(a))&b=\(enc(b))"),
              let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return nil }
        let art = (o["art"] as? String) ?? "aus"
        guard let p = o["plan"] as? [String: Any] else { return (art, nil) }
        func zahl(_ k: String) -> Double { (p[k] as? NSNumber)?.doubleValue ?? 0 }
        return (art, PlayerController.UebergangPlan(key: a + ">" + b, ueberlapp: zahl("ueberlapp"),
                                                    aStill: zahl("a_still"), bAb: zahl("b_ab"),
                                                    grund: (p["grund"] as? String) ?? art))
    }

    func settings() async throws -> UserSettings {
        try await get("/api/me/settings")
    }

    /// Play-Modi (Shuffle/Repeat) — serverseitig pro Profil, wie PWA.
    func playmode() async -> (shuffle: Bool, mode: RepeatMode) {
        guard let d = try? await data("/api/me/playmode"),
              let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return (false, .off) }
        let sh = (obj["shuffle"] as? String) ?? "off"
        let rp = (obj["repeat"] as? String) ?? "off"
        let mode: RepeatMode = rp == "one" ? .one : (rp == "all" ? .all : .off)
        return (sh != "off", mode)
    }
    func savePlaymode(shuffle: Bool, mode: RepeatMode) async {
        let rp = mode == .one ? "one" : (mode == .all ? "all" : "off")
        _ = try? await data("/api/me/playmode", method: "POST", json: ["shuffle": shuffle ? "on" : "off", "repeat": rp])
    }

    /// Wiedergabe-Einstellungen speichern (prebuffer/normalize/bg_keepalive).
    func saveSettings(_ fields: [String: Any]) async {
        _ = try? await data("/api/me/settings", method: "POST", json: fields)
    }

    /// Profil-Metadaten aendern (Name/Land/Filter). Self oder Admin.
    @discardableResult
    func updateProfile(_ id: String, fields: [String: Any]) async throws -> Profile {
        let d = try await data("/api/profiles/\(id)", method: "PUT", json: fields)
        return try JSONDecoder().decode(Profile.self, from: d)
    }

    /// Frischen sp_dc-Spotify-Cookie fuers Profil setzen.
    func setSpotifyCookie(_ id: String, sp_dc: String) async -> Bool {
        let d = try? await data("/api/profiles/\(id)/cookie/spotify", method: "POST", json: ["sp_dc": sp_dc])
        return d != nil
    }

    /// "Zuletzt geöffnet" (Recents-Feed). Robust dekodiert — ein einzelnes
    /// fehlerhaftes Item (z.B. ohne name) darf nicht die ganze Liste kippen.
    func recents(limit: Int = 20) async throws -> [HomeItem] {
        let d = try await data("/api/recents?limit=\(limit)")
        let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
        let items = (obj?["items"] as? [[String: Any]]) ?? []
        return items.compactMap { dict in
            guard let uri = dict["uri"] as? String, !uri.isEmpty else { return nil }
            return HomeItem(uri: uri,
                            name: (dict["name"] as? String) ?? "",
                            image: dict["image"] as? String,
                            sub: dict["sub"] as? String,
                            type: dict["type"] as? String)
        }
    }

    /// Wiedergabe-Verlauf laden.
    func history(limit: Int = 200) async throws -> [HistoryEntry] {
        struct R: Codable { let items: [HistoryEntry] }
        let r: R = try await get("/api/me/history?limit=\(limit)")
        return r.items
    }

    /// Track im Verlauf protokollieren (beim Abspielen).
    func postHistory(_ t: Track, contextName: String = "", contextURI: String = "") async {
        _ = try? await data("/api/me/history", method: "POST", json: [
            "kind": "track", "name": t.name, "artist": t.artist, "uri": t.uri,
            "image": t.image ?? "", "context_name": contextName, "context_uri": contextURI,
        ])
    }

    /// Hoerstatistik melden. Die App hat das bis August 2026 GAR NICHT getan —
    /// dadurch war alles, was in der App gehoert wurde, fuer die Statistik
    /// unsichtbar: kein play_count, kein Hoerprotokoll, und der Smart-Cache
    /// entschied nur anhand des Web-Players.
    func postPlayStats(videoId: String, track: Track, listened: Int, duration: Int,
                       completed: Bool, contextName: String = "", contextURI: String = "",
                       source: String = "", partial: Bool = false, spur: [String: Any]? = nil, plan: String = "",
                       laut: Double? = nil, ausgabe: String = "", kurz: Bool = false) async {
        guard !videoId.isEmpty, listened > 2 || kurz else { return }
        // Kennung: videoId, "navi-<id>" (Navidrome) oder "-" (unbekannt, der Server schlaegt nach)
        var body: [String: Any] = [
            "listened_sec": listened, "duration_sec": duration,
            "completed": completed, "partial": partial,
            "artist": track.artist, "title": track.name,
            "spotify_uri": track.uri, "album": track.album ?? "",
            "image": track.image ?? "",
            "context_uri": contextURI, "context_name": contextName,
            "source": source,
            "client": "ios",
            "device_id": UserDefaults.standard.string(forKey: "syncDeviceID") ?? "",
        ]
        if let spur { body["spur"] = spur }   // genaue Spur (Start, Spulen, Pausen, Lautstärke, Aktionen, Ende)
        if !plan.isEmpty { body["plan"] = plan }   // Auswahl von „Für dich“, verbindet Rohdaten und Ergebnis
        if let laut { body["laut"] = laut }        // Lautstärke beim Start
        if !ausgabe.isEmpty { body["ausgabe"] = ausgabe }   // Kopfhörer, Auto, Lautsprecher …
        if kurz { body["kurz"] = true }            // unter 3 s weitergedrückt: eigenes Protokoll, keine Statistik
        _ = try? await data("/api/yt/stats/\(videoId)", method: "POST", json: body)
    }

    /// Abonnierte Playlists (fuer "Abo"-Markierung in der Bibliothek).
    func subscriptions() async throws -> [SubItem] {
        let r: SubsResponse = try await get("/api/subscriptions")
        return r.subs
    }
    func subscribe(uri: String, name: String) async {
        _ = try? await data("/api/subscriptions", method: "POST", json: ["uri": uri, "name": name])
    }
    func unsubscribe(uri: String) async {
        _ = try? await data("/api/subscriptions/\(enc(uri))", method: "DELETE")
    }

    /// Playlist-Radio: 30 aehnliche Songs als neue Radio-Playlist.
    func startPlaylistRadio(uri: String, name: String) async -> RadioResponse? {
        let body: [String: Any] = ["type": "playlist", "uri": uri, "name": name]
        guard let d = try? await data("/api/radio", method: "POST", json: body) else { return nil }
        return try? JSONDecoder().decode(RadioResponse.self, from: d)
    }

    /// Suche + Shuffle bei lokalem Treffer: passender Spotify-Song. nil, wenn es keinen gibt.
    func autoplaySeed(name: String, artist: String) async -> String? {
        guard let d = try? await data("/api/autoplay/seed", method: "POST", json: ["name": name, "artist": artist]),
              let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
              (obj["ok"] as? Bool) == true else { return nil }
        return obj["seed"] as? String
    }

    /// Suche + Shuffle: naechste Songs aus Spotifys Station. nil bei Fehler.
    // MARK: Einfach hören (Knopf „Keine Ahnung, was du hören sollst?“, Server-Wiki `einfach-hoeren`)
    struct LaufStatus: Decodable {
        let ok: Bool; let frei: Bool?; let name: String?; let entdecker: Bool?; let house: Bool?
        // Karten auf der Startseite: Cover (vorderstes zuerst) und Kartenfarbe als „#rrggbb“
        let covers: [String]?; let entdecker_covers: [String]?; let farbe: String?; let entdecker_farbe: String?
        let house_covers: [String]?; let house_farbe: String?
        let charts: Bool?; let charts_covers: [String]?; let charts_farbe: String?
        let fuerdich: Bool?; let fuerdich_covers: [String]?; let fuerdich_farbe: String?
    }
    struct LaufAntwort: Decodable {
        let ok: Bool; let sitzung: String?; let tracks: [Track]?; let error: String?
        let behalten: [String]?; let ersetzen: Bool?
        /// Knopf nach Unterbrechung: derselbe Lauf, erster Song ab `pos` Sekunden (Server seit 12.12.2026)
        let fortsetzen: Bool?; let pos: Double?
        /// Live-Set: der laufende Song mit seinem neuen Ende (bzw. der neue nach dem Wegdrücken) und das Ende des alten
        let aktuell: Track?; let vorher_ende: Double?
    }
    /// Grund je Song („weil du Adele oft hörst“), steht neben dem Track im Feld „lauf“.
    private struct LaufGruende: Decodable {
        struct Item: Decodable { let uri: String; let lauf: Meta?; struct Meta: Decodable { let grund: String?; let plan: String? } }
        let tracks: [Item]?
    }
    /// Jahresrückblick (nil bei Fehler). Ob er gezeigt wird, sagt `aktiv` (Server: Dezember/Januar).
    func rueckblick() async -> Rueckblick? {
        guard let d = try? await data("/api/rueckblick") else { return nil }
        return try? JSONDecoder().decode(Rueckblick.self, from: d)
    }
    func laufStatus() async -> LaufStatus? {
        guard let d = try? await data("/api/lauf/status") else { return nil }
        return try? JSONDecoder().decode(LaufStatus.self, from: d)
    }
    /// start / next / feedback. 409 bei start = Geschmacksprofil (bzw. Vorrat von „Nur Neues“) wird gerade gebaut.
    /// modus "entdecker" = Nur Neues (/api/entdecker/…), "house" = House & Dance (/api/house/…), sonst Einfach hören (/api/lauf/…).
    func lauf(_ was: String, _ body: [String: Any], modus: String? = nil) async -> (antwort: LaufAntwort?, gruende: [String: String], status: Int, plaene: [String: String]) {
        do {
            let pfad = ["entdecker", "house", "charts", "fuerdich"].contains(modus ?? "") ? "/api/\(modus!)/" : "/api/lauf/"
            let d = try await data(pfad + was, method: "POST", json: body)
            let a = try? JSONDecoder().decode(LaufAntwort.self, from: d)
            var g: [String: String] = [:], pl: [String: String] = [:]
            for i in (try? JSONDecoder().decode(LaufGruende.self, from: d))?.tracks ?? [] {
                if let x = i.lauf?.grund, !x.isEmpty { g[i.uri] = x }
                if let x = i.lauf?.plan, !x.isEmpty { pl[i.uri] = x }
            }
            return (a, g, 200, pl)
        } catch APIError.http(let code) {
            return (nil, [:], code, [:])
        } catch {
            return (nil, [:], 0, [:])
        }
    }

    /// Ungefährer Ort fürs Wetter ({lat, lon} oder {aus: true}), siehe WetterOrt.
    func wetterOrt(_ body: [String: Any]) async {
        _ = try? await data("/api/umfeld/ort", method: "POST", json: body)
    }

    func autoplayNext(seed: String, played: [String]) async -> [Track]? {
        let body: [String: Any] = ["seed": seed, "played": played]
        guard let d = try? await data("/api/autoplay/next", method: "POST", json: body),
              let r = try? JSONDecoder().decode(RadioResponse.self, from: d), r.ok else { return nil }
        return r.tracks ?? []
    }

    /// Song-Radio: erstellt serverseitig eine Radio-Playlist (30 Songs) und gibt deren URI zurueck.
    func startRadio(track: Track) async throws -> RadioResponse {
        let seed: [String: Any] = [
            "uri": track.uri, "name": track.name, "artist": track.artist,
            "image": track.image ?? "", "album": track.album ?? "",
            "duration_ms": track.duration_ms ?? 0,
        ]
        let body: [String: Any] = [
            "type": "track", "uri": track.uri,
            "name": "\(track.artist) — \(track.name)",
            "artist_uri": track.artists?.first?.uri ?? "",
            "seed_track": seed,
        ]
        let d = try await data("/api/radio", method: "POST", json: body)
        return try JSONDecoder().decode(RadioResponse.self, from: d)
    }
}

// MARK: - Verweise für Songs ohne Spotify-Daten
extension APIClient {
    /// Spotify-Eintrag zu einem lokalen, YouTube- oder Radio-Song. Gleiches Album geht vor.
    func spotifyMatch(for t: Track) async -> (track: Track?, artist: Card?) {
        let artist = t.artist.components(separatedBy: ",").first?.trimmingCharacters(in: .whitespaces) ?? ""
        guard let r = try? await search("\(t.name) \(artist)") else { return (nil, nil) }
        let want = artist.lowercased()
        let hits = (r.tracks ?? []).filter { $0.artist.lowercased().contains(want) }
        return (hits.first { $0.album == t.album } ?? hits.first,
                (r.artists ?? []).first { $0.name.lowercased() == want })
    }
    func artistURI(of t: Track) async -> String? {
        if let u = t.artists?.first?.uri, !u.isEmpty { return u }
        let hit = await spotifyMatch(for: t)
        if let u = hit.track?.artists?.first?.uri, !u.isEmpty { return u }
        return hit.artist?.uri
    }
    func albumURI(of t: Track) async -> String? {
        if let u = t.album_uri, !u.isEmpty { return u }
        // Lokale Songs bleiben im eigenen Album
        if t.isLocal, let album = t.album, !album.isEmpty,
           let r = try? await search(album),
           let hit = (r.local_albums ?? []).first(where: { $0.name.caseInsensitiveCompare(album) == .orderedSame }) {
            return hit.uri
        }
        return await spotifyMatch(for: t).track?.album_uri
    }
}

struct RadioResponse: Codable {
    let ok: Bool
    let playlist_uri: String?
    let name: String?
    let image: String?
    let tracks: [Track]?
    let error: String?
}
