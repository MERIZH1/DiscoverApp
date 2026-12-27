import SwiftUI
import Foundation
import AVFoundation
import MediaPlayer
import UIKit

enum RepeatMode { case off, all, one }

/// Gesamter Player-Zustand fuer Session-Persistenz (ganze Queue + Position).
struct PlayerSnapshot: Codable { let tracks: [Track]; let index: Int; let original: [Track]?; var autoplaySeed: String? = nil
    var laufSitzung: String? = nil; var laufGruende: [String: String]? = nil; var laufModus: String? = nil }

/// Hochfrequente Wiedergabe-Position. Bewusst SEPARAT vom PlayerController,
/// damit die Sekunden-Ticks NICHT alle Views (Listen, offene Menues) neu
/// rendern — nur der Player-Screen beobachtet diese Uhr.
@MainActor
final class PlaybackClock: ObservableObject {
    /// App nicht sichtbar: die Zeit läuft weiter, aber niemand rechnet Ansichten neu (22.12.2026, Akku)
    var still = false { didSet { if oldValue && !still { objectWillChange.send() } } }
    private var zeit = 0.0
    var time: Double {
        get { zeit }
        set { if !still { objectWillChange.send() }; zeit = newValue }
    }
    @Published var duration: Double = 0
}

/// Liest den ICY-StreamTitle (laufender Song) aus einem Live-Radio-Stream.
/// (SHOUTcast/Icecast senden den aktuellen Titel als Timed-Metadata.)
final class ICYMetadataReader: NSObject, AVPlayerItemMetadataOutputPushDelegate {
    var onTitle: ((String) -> Void)?
    nonisolated func metadataOutput(_ output: AVPlayerItemMetadataOutput,
                                    didOutputTimedMetadataGroups groups: [AVTimedMetadataGroup],
                                    from track: AVPlayerItemTrack?) {
        // Viele Sender schicken mehrere Felder (Songtitel + Sender-Motto/Werbung).
        // Gezielt den Songtitel waehlen: StreamTitle / commonKey title; Artist ggf. davor.
        var title: String?, artist: String?, fallback: String?
        for group in groups {
            for item in group.items {
                guard let s = item.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { continue }
                let id = (item.identifier?.rawValue ?? "").lowercased()
                let common = (item.commonKey?.rawValue ?? "").lowercased()
                if common == "title" || id.contains("streamtitle") || id.hasSuffix("/title") || id.contains("songtitle") {
                    title = s
                } else if common == "artist" || id.contains("artist") {
                    artist = s
                } else if fallback == nil {
                    fallback = s
                }
            }
        }
        let result: String?
        if let t = title { result = artist.map { "\($0) – \(t)" } ?? t }
        else { result = fallback }
        if let r = result, !r.isEmpty { onTitle?(r) }
    }
}

/// Nativer Player: Queue + AVPlayer + Lock-Screen. Spielt Tracks (ueber das
/// Backend aufgeloest) und Live-Radio (direkte Stream-URL). Komplett nativ.
/// Hoerstand von Podcast-Folgen — LOKAL auf diesem Geraet (UserDefaults).
/// Bewusst nicht auf dem Server: jedes Geraet hat seinen eigenen Stand.
enum PodcastProgress {
    private static let posKey = "podcastProgress.v1"
    private static let tsKey  = "podcastProgressTs.v1"

    private static var positions: [String: Double] {
        (UserDefaults.standard.dictionary(forKey: posKey) as? [String: Double]) ?? [:]
    }
    private static var stamps: [String: Double] {
        (UserDefaults.standard.dictionary(forKey: tsKey) as? [String: Double]) ?? [:]
    }

    /// Gespeicherte Position (0 = kein brauchbarer Stand).
    static func get(_ uri: String) -> Double {
        guard !uri.isEmpty else { return 0 }
        let p = positions[uri] ?? 0
        return p > 15 ? p : 0
    }

    /// Speichert den Stand. Unter 15s wird nichts gemerkt (kurzes Reinhoeren),
    /// ab 30s vor Schluss gilt die Folge als gehoert -> Eintrag faellt weg.
    static func set(_ uri: String, pos: Double, dur: Double) {
        guard !uri.isEmpty, pos.isFinite else { return }
        var p = positions
        var t = stamps
        if dur > 0, pos >= dur - 30 {
            p.removeValue(forKey: uri); t.removeValue(forKey: uri)
        } else if pos > 15 {
            p[uri] = pos.rounded(); t[uri] = Date().timeIntervalSince1970
        } else {
            return
        }
        if p.count > 300 {                                  // aelteste ausduennen
            for key in t.sorted(by: { $0.value < $1.value }).prefix(p.count - 300).map(\.key) {
                p.removeValue(forKey: key); t.removeValue(forKey: key)
            }
        }
        UserDefaults.standard.set(p, forKey: posKey)
        UserDefaults.standard.set(t, forKey: tsKey)
    }
}

/// Robuste Audio-Session-Aktivierung: Kategorie .playback + aktiv, mit einmaligem
/// Retry. Direkt nach dem Resume aus langer Hintergrund-Suspendierung verweigert
/// iOS die Aktivierung manchmal (eine andere App haelt noch die Session) -> ohne
/// Retry laeuft die Timeline dann STUMM weiter ("kein Ton, Balken laeuft").
enum AudioSessionManager {
    private static let queue = DispatchQueue(label: "discover.audiosession", qos: .userInitiated)
    /// setActive kann den aufrufenden Thread spuerbar blockieren, also nie im Main-Thread.
    static func activate() { queue.async { activateNow() } }
    private static func activateNow() {
        let s = AVAudioSession.sharedInstance()
        do {
            try s.setCategory(.playback, mode: .default, options: [])
            try s.setActive(true)
        } catch {
            queue.asyncAfter(deadline: .now() + 0.35) {
                try? s.setCategory(.playback, mode: .default, options: [])
                try? s.setActive(true)
            }
        }
    }
}

/// Nur das, was Listen wissen muessen: Welcher Song laeuft, ist der Player sichtbar.
/// Listen beobachten dies statt des ganzen Players. Sonst rechnet jeder Knopfdruck
/// Bibliothek, Suche und Playlists im Hintergrund komplett neu.
@MainActor
final class NowPlayingState: ObservableObject {
    @Published private(set) var track: Track?
    @Published var hasContent = false
    /// Song, der hier läuft (PlayerController), und der auf einem anderen Gerät (SyncManager).
    /// Spielt ein anderes Gerät, leuchtet dessen Song in den Listen, wie in der Leiste unten.
    /// Vorher blieb die Markierung auf dem Song stehen, der zuletzt hier lief.
    var local: Track? { didSet { refresh() } }
    var remote: Track? { didSet { refresh() } }
    private func refresh() {
        let t = remote ?? local
        if track?.id != t?.id { track = t }
    }
}

/// Player fuer Aktionen, ohne seine Aenderungen zu beobachten.
private struct PlayerRefKey: EnvironmentKey { static let defaultValue: PlayerController? = nil }
extension EnvironmentValues {
    var playerRef: PlayerController? {
        get { self[PlayerRefKey.self] }
        set { self[PlayerRefKey.self] = newValue }
    }
}

@MainActor
final class PlayerController: ObservableObject {
    let nowState = NowPlayingState()
    private func syncNowState() {
        if nowState.local?.id != current?.id { nowState.local = current }
        if nowState.hasContent != hasContent { nowState.hasContent = hasContent }
    }
    @Published private(set) var queue: [Track] = [] { didSet { syncNowState() } }   // physische Playback-Queue (ggf. geshuffelt)
    @Published private(set) var index: Int = 0 { didSet { syncNowState() } }
    private var original: [Track] = []                       // Anzeige-Reihenfolge (zum Entshufflen)
    @Published private(set) var manualQueue: [Track] = []    // Play-Next / Add-to-Queue (wird zuerst gespielt)
    @Published private(set) var isPlaying = false {
        didSet {
            if isPlaying != oldValue {
                NoiseEngine.shared.musicPlaying = isPlaying
                ConnectKeepAlive.shared.playerChanged(playing: isPlaying)
            }
        }
    }
    // currentTime/duration leben in der separaten Uhr (kein Listen-Rerender pro Tick)
    let clock = PlaybackClock()
    var currentTime: Double { get { clock.time } set { clock.time = newValue } }
    var duration: Double { get { clock.duration } set { clock.duration = newValue } }
    @Published private(set) var loading = false
    /// Soll spielen, aber es kommt noch kein Ton. Die Knoepfe zeigen dann Laden statt Pause.
    @Published private(set) var buffering = false
    private var outputObs: [NSKeyValueObservation] = []
    private func updateBuffering() {
        let b = wantPlay && (player.timeControlStatus != .playing || player.currentItem?.status != .readyToPlay)
        if b != buffering { buffering = b }
    }
    @Published var shuffle = false
    @Published var repeatMode: RepeatMode = .off
    @Published private(set) var isRadio = false { didSet { syncNowState() } }
    private var radioStation: RadioStation?
    private var radioRetries = 0
    @Published private(set) var source = ""   // "youtube" | "navidrome"
    @Published private(set) var streamCache = ""   // "file" = spielt aus lokaler Datei
    @Published private(set) var videoId = ""       // laufendes YouTube-Video (für „Falsche Fassung“)
    @Published private(set) var ytSicher = true    // false = unsichere Zuordnung (Server: unter 150 Punkten)
    private var radioTitle = ""
    private var radioFavicon: String?
    @Published private(set) var radioNowPlaying = ""   // ICY-StreamTitle (laufender Song im Radio)
    private let metaReader = ICYMetadataReader()
    private var primedNotLoaded = false   // letzter Song wiederhergestellt, aber noch nicht gestreamt
    private var failedOffline: Set<String> = []   // Offline-Dateien, die diese Session nicht liefen -> streamen
    private var streamRetried: Set<String> = []   // gestreamte Tracks, die nach Fehler schon 1x frisch geladen wurden
    private var hlsFallback: (uri: String, url: URL)?
    private var hlsWatchdog: Task<Void, Never>?
    private var streamDurations: [String: Double] = [:] // echte Dauer aus /api/stream-url, auch fuer Prebuffer
    private var durationDiagLogged = Set<String>()
    private var wantPlay = false                   // Absicht zu spielen -> beim readyToPlay durchsetzen (gegen 2x-play)
    private var streamFailStreak = 0               // Skip-on-Error: Stream-Fehler in Folge (Cap gegen Endlos-Skip)
    private var endStallTicks = 0                  // Auto-Advance-Fallback: Ticks am Track-Ende ohne Fortschritt
    private var lastStallTime = -1.0               // letzte Position fuer die Stillstands-Erkennung
    var profileScope = ""                 // fuer profil-spezifische Persistenz
    weak var downloads: DownloadManager?  // Offline-Wiedergabe
    @Published var sleepRemaining = 0     // Sekunden, 0 = aus
    @Published var sleepAtEnd = false     // bis Songende
    private var sleepDeadline: Date?      // absolute Deadline -> im Time-Observer geprueft (laeuft auch im Hintergrund)
    // Übergänge (AUFTRAG 6.2), je Profil am Server: aus | lueckenlos | blende | automix. Technik: zwei Player
    // (applyFade/beginCrossfade/completeCrossfade). Je Wechsel kommt ein Plan vom Server (/api/uebergang):
    // Überlappung, Stille am Ende von A (wird abgeschnitten), Stille am Anfang von B (wird übersprungen).
    // Bei „aus“ komplett inaktiv -> Normalpfad unberührt.
    struct UebergangPlan { let key: String; let ueberlapp: Double; let aStill: Double; let bAb: Double; let grund: String }
    @Published var uebergang: String = UserDefaults.standard.string(forKey: "uebergang")
        ?? (UserDefaults.standard.integer(forKey: "crossfadeSeconds") > 0 ? "blende" : "aus") {
        didSet {
            UserDefaults.standard.set(uebergang, forKey: "uebergang")
            if uebergang == "aus" { player.volume = 1 }
            xfPlan = nil
        }
    }
    /// Länge beim Überblenden (und bei Automix ohne Messung), 1–12 s.
    @Published var crossfadeSeconds: Int = max(1, UserDefaults.standard.integer(forKey: "crossfadeSeconds") == 0 ? 6
                                               : UserDefaults.standard.integer(forKey: "crossfadeSeconds")) {
        didSet {
            UserDefaults.standard.set(crossfadeSeconds, forKey: "crossfadeSeconds")
            xfPlan = nil
        }
    }
    private var xfPlan: UebergangPlan?
    private var xfPlanLaedt = ""
    private var xfDauer: Double = 0        // Überlappung des laufenden Übergangs
    private var xfEnde: Double = 0         // wo der ausgehende Song endet (Dauer minus Stille am Ende)
    private var xfStartTask: Task<Void, Never>?
    private var xfVorab: (uri: String, item: AVPlayerItem)?    // nächster Song samt Klang, kurz vor dem Übergang gebaut
    // Wiedergabe-Tempo (1.0 = normal). AVPlayer haelt die Tonhoehe konstant.
    @Published var playbackRate: Double = {
        let v = UserDefaults.standard.double(forKey: "playbackRate"); return v > 0 ? v : 1.0
    }() {
        didSet {
            UserDefaults.standard.set(playbackRate, forKey: "playbackRate")
            if isPlaying && !isRadio { player.rate = Float(playbackRate) }
        }
    }
    // Equalizer-Preset (Index in EQPreset.all; 0 = Aus). Opt-in: bei "Aus" kein Tap.
    @Published var eqPresetIndex: Int = UserDefaults.standard.integer(forKey: "eqPresetIndex") {
        didSet {
            UserDefaults.standard.set(eqPresetIndex, forKey: "eqPresetIndex")
            applyEQToCurrent()
        }
    }
    /// Alle Songs gleich laut (Pegel.swift), Einstellung `normalize_volume` des Profils.
    @Published var normalisieren: Bool = UserDefaults.standard.bool(forKey: "normalisieren") {
        didSet {
            UserDefaults.standard.set(normalisieren, forKey: "normalisieren")
            KlangraumZiel.shared.s = Float(klangraumStaerke())
            applyEQToCurrent()
        }
    }
    private var eqPreset: EQPreset {
        EQPreset.all.indices.contains(eqPresetIndex) ? EQPreset.all[eqPresetIndex] : EQPreset.all[0]
    }
    // Klangraum (Klangraum.swift): voller Klang bei leiser Lautstärke, je Ausgabegerät gemerkt.
    // Standard überall an (Max, 20.12.2026); laut gehört, etwa im Auto, tut er ohnehin nichts.
    @Published private(set) var klangraumAn = false
    @Published private(set) var klangraumAusgabe = ""
    private var klangraumRouteId = ""
    private var klangraumRouten: [String: Bool] = (UserDefaults.standard.dictionary(forKey: "klangraumRouten") as? [String: Bool]) ?? [:]

    var current: Track? { queue.indices.contains(index) ? queue[index] : nil }
    var hasContent: Bool { current != nil || isRadio }
    var isEpisode: Bool { !isRadio && (current?.uri.hasPrefix("spotify:episode:") ?? false) }
    var displayTitle: String { isRadio ? radioTitle : (current?.name ?? "") }
    var displayArtist: String { isRadio ? (radioNowPlaying.isEmpty ? "Live-Radio" : radioNowPlaying) : (current?.artist ?? "") }
    var displayImage: String? { isRadio ? radioFavicon : current?.image }
    var upNext: [Track] { manualQueue + (index + 1 < queue.count ? Array(queue[(index+1)...]) : []) }

    /// Fisher-Yates wie PWA. anchor != nil -> der Track bleibt vorne (Pos 0).
    private func fisherYates(_ arr: [Track], anchor: Track?) -> [Track] {
        var a = arr
        var start = 0
        if let k = anchor, let ki = a.firstIndex(where: { $0.uri == k.uri }) {
            if ki != 0 { a.swapAt(0, ki) }
            start = 1
        }
        if a.count > start + 1 {
            for i in stride(from: a.count - 1, through: start + 1, by: -1) {
                let j = start + Int.random(in: 0...(i - start))
                a.swapAt(i, j)
            }
        }
        return a
    }

    // Zwei Player fuer echtes ueberlappendes Crossfade (v2). `player` = aktiver/
    // getrackter Player; `idlePlayer` = der andere (spielt den eingehenden Track
    // waehrend der Ueberblende). Bei crossfade=0 wird der zweite nie benutzt.
    private let playerA = AVPlayer()
    private let playerB = AVPlayer()
    private var activeIsA = true
    private var player: AVPlayer { activeIsA ? playerA : playerB }
    private var idlePlayer: AVPlayer { activeIsA ? playerB : playerA }
    private var crossfading = false
    private var xfTarget: Track?
    // Prebuffer: die naechsten N Tracks (N = Offline-Buffer-Einstellung) werden als
    // Temp-Dateien vorgeladen -> sofort/offline bereit, smoothes Crossfade.
    var prebufferCount = UserDefaults.standard.integer(forKey: "prebufferCount")
    private var prebuf: [String: URL] = [:]
    private var prebufBusy: Set<String> = []
    private var prebufTasks: [String: Task<Void, Never>] = [:]
    private var timeObserver: Any?
    private var metaDur: Double = 0   // echte Dauer aus der Stream-Antwort (Fallback gegen iOS-Doppel-Dauer)
    private var statusObs: NSKeyValueObservation?
    private var pendingSeek: Double = 0        // gespeicherter Podcast-Stand, gesetzt beim Laden
    var handoffPosition: Double = 0            // Stelle beim Übernehmen von einem anderen Gerät
    private var lastPodSave = Date.distantPast
    private var endObs: NSObjectProtocol?
    private let api: APIClient

    init(api: APIClient) {
        self.api = api
        AudioSessionManager.activate()
        setupRemoteCommands()
        addTimeObserver()
        outputObs = [playerA, playerB].map { candidate in
            candidate.observe(\.timeControlStatus) { [weak self] p, _ in
                Task { @MainActor in
                    self?.updateBuffering()
                    self?.checkExternalPause(p)
                    self?.qualTon(p)
                }
            }
        }
        observeAudioSession()
        spurLautObs = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.new]) { [weak self] s, _ in
            let v = Double(s.outputVolume)
            Task { @MainActor in self?.spurLautstaerke(v); self?.klangraumNachregeln() }
        }
        klangraumRouteLesen()
        let nc = NotificationCenter.default
        for (name, sichtbar) in [(UIApplication.didEnterBackgroundNotification, 0), (UIApplication.willEnterForegroundNotification, 1)] {
            sessionObs.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.clock.still = sichtbar == 0
                    if sichtbar == 0 { AkkuMess.shared.hinten() } else if let z = AkkuMess.shared.vorn() { self.diag("akku", z) }
                    guard self.statSpur != nil else { return }
                    self.spurEv(["b", self.spurRel, Self.r1(self.currentTime), sichtbar])
                }
            })
        }
        api.spurHook = { [weak self] pfad, methode, koerper in self?.spurNetz(pfad, methode, koerper) }
    }

    /// Jeder Song darf „Stereo räumlich“ aus dem Kontrollzentrum nutzen (AirPods).
    /// Ohne diese Freigabe räumlicht iOS nur Mehrkanal-Ton, Musik blieb also unverändert.
    private func makeItem(_ url: URL) -> AVPlayerItem {
        let item = AVPlayerItem(url: url)
        item.allowedAudioSpatializationFormats = .monoStereoAndMultichannel
        return item
    }

    // MARK: - Unterbrechungen (Anruf, Siri, andere App, Kontrollzentrum)
    // Hielt iOS die Wiedergabe an, merkte die App das bisher nicht: Sie hielt sich weiter für
    // „spielend“, die Knöpfe hingen, und im Hintergrund fror iOS sie ein, weil kein Ton mehr
    // kam (08.11.2026: Musik stoppte beim Öffnen des Kontrollzentrums). Jetzt wie andere
    // Musik-Apps: Zustand angleichen, nach kurzen Unterbrechungen weiterspielen,
    // Kopfhörer raus = Pause. Jedes Ereignis landet als [BG]-Zeile im Server-Log.
    private var interruptedWhilePlaying = false
    private var interruptStart = Date.distantPast
    private var lastSessionEvent = Date.distantPast
    private var lastExtResume = Date.distantPast
    private var sessionObs: [NSObjectProtocol] = []

    private func observeAudioSession() {
        let nc = NotificationCenter.default
        sessionObs.append(nc.addObserver(forName: AVAudioSession.interruptionNotification,
                                         object: nil, queue: .main) { [weak self] n in
            let typeRaw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let optRaw = n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let reason = n.userInfo?[AVAudioSessionInterruptionReasonKey] as? UInt ?? 0
            Task { @MainActor in self?.handleInterruption(typeRaw, optRaw, reason) }
        })
        sessionObs.append(nc.addObserver(forName: AVAudioSession.routeChangeNotification,
                                         object: nil, queue: .main) { [weak self] n in
            let raw = n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ?? 0
            let prev = (n.userInfo?[AVAudioSessionRouteChangePreviousRouteKey] as? AVAudioSessionRouteDescription)?
                .outputs.map { $0.portType.rawValue }.joined(separator: "+") ?? ""
            Task { @MainActor in self?.handleRouteChange(raw, prev: prev) }
        })
        sessionObs.append(nc.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification,
                                         object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.lastSessionEvent = Date()
                self.diag("audio_reset", self.trackDiag(self.current))
                AudioSessionManager.activate()
            }
        })
    }

    private func handleInterruption(_ typeRaw: UInt?, _ optRaw: UInt, _ reason: UInt) {
        lastSessionEvent = Date()
        guard let raw = typeRaw, let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        if type == .began {
            // Grund 1 = die App war eingefroren, die Meldung kommt erst beim Aufwachen: nichts verpasst.
            if reason == 1 { diag("audio_interrupt", "began reason=1 (war eingefroren)"); return }
            let was = wantPlay || isPlaying
            interruptedWhilePlaying = was
            interruptStart = Date()
            diag("audio_interrupt", "began playing=\(was) reason=\(reason) \(trackDiag(current))")
            guard was else { return }
            // Erst den stummen Wach-Ton sperren, sonst nähme er der anderen App den Ton wieder weg.
            ConnectKeepAlive.shared.yieldToOtherAudio()
            wantPlay = false; isPlaying = false; updateBuffering(); updateRate()
        } else {
            let opts = AVAudioSession.InterruptionOptions(rawValue: optRaw)
            let other = AVAudioSession.sharedInstance().isOtherAudioPlaying
            let secs = Date().timeIntervalSince(interruptStart)
            // Apple: weiter, wenn iOS es erlaubt. Dazu: kurze Unterbrechung ohne fremden Ton
            // (z.B. Systemfenster) -> ebenfalls weiter, so wie andere Musik-Apps.
            let go = interruptedWhilePlaying && (opts.contains(.shouldResume) || (secs < 20 && !other))
            diag("audio_interrupt", "ended shouldResume=\(opts.contains(.shouldResume)) other=\(other) secs=\(Int(secs)) resume=\(go)")
            interruptedWhilePlaying = false
            if go { resume() }
        }
    }

    private func handleRouteChange(_ raw: UInt, prev: String) {
        lastSessionEvent = Date()
        let reason = AVAudioSession.RouteChangeReason(rawValue: raw)
        let warAn = klangraumAn
        klangraumRouteLesen()
        if klangraumAn != warAn { applyEQToCurrent() }
        if reason != .categoryChange {
            let now = AVAudioSession.sharedInstance().currentRoute.outputs.map { $0.portType.rawValue }.joined(separator: "+")
            diag("audio_route", "reason=\(raw) from=\(prev) to=\(now) playing=\(isPlaying) klangraum=\(klangraumAn)")
        }
        // Kopfhörer raus oder AirPods weg: AVPlayer hält selbst an, die App zeigt Pause.
        if reason == .oldDeviceUnavailable, wantPlay || isPlaying {
            wantPlay = false; player.pause(); isPlaying = false; updateBuffering(); updateRate()
        }
    }

    /// AVPlayer steht, obwohl die App spielen will, und keine Unterbrechung erklärt es:
    /// einmal weiterspielen. Hält er binnen 20 s wieder an, gilt das als echte Pause.
    private func checkExternalPause(_ p: AVPlayer) {
        guard p === player, p.timeControlStatus == .paused, wantPlay, !loading, !crossfading,
              let item = p.currentItem, item.status == .readyToPlay else { return }
        let seen = Date()
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard let self, p === self.player, p.timeControlStatus == .paused, self.wantPlay,
                  !self.loading, !self.crossfading, p.currentItem === item else { return }
            if self.lastSessionEvent > seen.addingTimeInterval(-2) { return }   // Unterbrechung/Kopfhörer
            let pos = CMTimeGetSeconds(item.currentTime())
            let raw = CMTimeGetSeconds(item.duration)
            var end = self.duration > 0 ? self.duration : Double.infinity
            if raw.isFinite, raw > 0 { end = min(end, raw) }
            if pos.isFinite, end.isFinite, pos >= end - 2 { return }   // Songende regelt next()
            let state = UIApplication.shared.applicationState.rawValue
            if Date().timeIntervalSince(self.lastExtResume) < 20 {
                self.diag("player_paused_ext", "\(self.trackDiag(self.current)) pos=\(Int(pos)) app=\(state) -> Pause")
                self.wantPlay = false; self.isPlaying = false; self.updateBuffering(); self.updateRate()
                return
            }
            self.lastExtResume = Date()
            self.diag("player_paused_ext", "\(self.trackDiag(self.current)) pos=\(Int(pos)) app=\(state) -> weiter")
            self.startOutput()
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if p === self.player, p.currentItem === item, self.wantPlay, p.timeControlStatus == .paused {
                self.diag("player_paused_ext", "\(self.trackDiag(self.current)) weiter ging nicht -> Pause")
                self.wantPlay = false; self.isPlaying = false; self.updateBuffering(); self.updateRate()
            }
        }
    }

    private(set) var ctxName = ""
    private(set) var ctxURI = ""   // aktuell laufender Playlist-/Album-Kontext (fuer "Zu Playlist"-Sortierung lesbar)
    // Fuer die Hoerstatistik: welches YT-Video laeuft, zu welchem Track, und
    // ob wir es fuer diesen Durchlauf schon gemeldet haben.
    private var statVid = ""
    private var statTrack: Track?
    private var statSent = false
    private var statCtxName = "", statCtxURI = "", statSource = ""   // Stand beim Start des Songs
    /// Genaue Spur (04.12.2026 neue Songs, seit 19.12.2026 abends JEDER Song, wie im Web; Max: „alle Rohdaten der
    /// Reaktionen aufnehmen“): Start mit Anlass, Spulen (von, bis), Pause, weiter, Lautstärke (l), App im
    /// Vordergrund/Hintergrund (b), Aktionen am laufenden Song (a: Herz, Playlist, Künstlerseite …), Ende mit Grund;
    /// dazu die echte Hörzeit ohne Gespultes. Ausgewertet wird auf dem Server (Wiki `statistik`).
    private struct SpurRec { var start = Date(); var ev: [[Any]] = [["s", 0.0, 0.0]]; var gehoert = 0.0; var pos = 0.0 }
    private var statSpur: SpurRec?
    private var statLaut: Double?                    // Umstände beim Start (22.12.2026): Lautstärke und Ausgabe
    private var statAusgabe = ""
    private var statPlan = ""                         // Kennung der Auswahl („Für dich“), verbindet Plan und Ergebnis
    private var laufPlaene: [String: String] = [:]    // uri → plan aus den Antworten des Servers
    private var spurWechsel: (g: String, t: Date)?    // warum der Song wechselt: weiter / zurueck / auto / zu
    private var spurLautObs: NSKeyValueObservation?
    private var spurLautTask: Task<Void, Never>?
    private static func r1(_ x: Double) -> Double { x.isFinite ? (max(0, x) * 10).rounded() / 10 : 0 }
    private func spurEv(_ ev: [Any]) {
        guard var sp = statSpur, !statSent, sp.ev.count < 150 else { return }
        sp.ev.append(ev); statSpur = sp
    }
    private func spurMerk(_ g: String) { spurWechsel = (g, Date()) }
    /// Bis der nächste Song wirklich startet, kann die Adresse ein paar Sekunden brauchen: Merker gilt 15 s.
    private var spurGrund: String {
        guard let w = spurWechsel, Date().timeIntervalSince(w.t) < 15 else { return "" }
        return w.g
    }
    /// Aktion am laufenden Song (uri leer = gilt immer). Dieselbe Aktion binnen 2 s zählt einmal.
    func spurAktion(_ name: String, uri: String = "") {
        guard let sp = statSpur, !statSent else { return }
        if !uri.isEmpty, let t = statTrack, t.uri != uri { return }
        if let l = sp.ev.last, (l.first as? String) == "a", l.count > 3, (l[3] as? String) == name,
           spurRel - ((l[1] as? Double) ?? 0) < 2 { return }
        spurEv(["a", spurRel, Self.r1(currentTime), name])
    }
    /// Anfragen an den Server, die den laufenden Song betreffen, als Aktion mitschreiben (wie `_spurNetz` im Web).
    private func spurNetz(_ pfad: String, _ methode: String, _ koerper: String) {
        guard statSpur != nil, !statSent, let t = statTrack else { return }
        let p = pfad.removingPercentEncoding ?? pfad
        if methode == "GET" {
            if p.hasPrefix("/api/artist/"), (t.artists ?? []).contains(where: { !($0.uri ?? "").isEmpty && p.contains($0.uri ?? "") }) {
                spurAktion("kuenstler")
            } else if p.hasPrefix("/api/album/"), let a = t.album_uri, !a.isEmpty, p.contains(a) {
                spurAktion("album")
            } else if p.hasPrefix("/api/lyrics?"), p.contains("title=" + t.name) {
                spurAktion("songtext")
            }
            return
        }
        guard methode == "POST", !t.uri.isEmpty, koerper.contains(t.uri) else { return }
        let b = (try? JSONSerialization.jsonObject(with: Data(koerper.utf8))) as? [String: Any] ?? [:]
        let pp = p.split(separator: "?").first.map(String.init) ?? p
        let name: String
        switch pp {
        case "/api/liked": name = (b["liked"] as? Bool) == false ? "herz_weg" : "herz"
        case "/api/add-track", "/api/add-tracks": name = "playlist"
        case "/api/remove-track": name = "aus_playlist"
        case "/api/yt/falsche-fassung": name = "falsche_fassung"
        case "/api/yt/fix-kandidaten": name = "zuordnen"
        case "/api/yt/override", "/api/yt/pin-track": name = "zuordnung"
        case "/api/radio": name = "radio"
        default:
            if pp.hasSuffix("/feedback"), let a = b["aktion"] as? String, ["mehr", "weniger", "neutral", "nie_zeit"].contains(a) {
                name = a
            } else { return }
        }
        spurAktion(name)
    }
    /// Lautstärke (Hardware-Tasten): 1 s nach der letzten Änderung ein Eintrag
    private func spurLautstaerke(_ v: Double) {
        spurLautTask?.cancel()
        spurLautTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard let self, !Task.isCancelled, self.statSpur != nil else { return }
            self.spurEv(["l", self.spurRel, Self.r1(self.currentTime), (v * 100).rounded() / 100, 0])
        }
    }
    private var spurRel: Double { Self.r1(Date().timeIntervalSince(statSpur?.start ?? Date())) }
    private var spurLetzte: String { (statSpur?.ev.last?.first as? String) ?? "" }
    private func spurTick() {
        guard var sp = statSpur, !statSent else { return }
        let d = currentTime - sp.pos
        if isPlaying, liveSeeks == 0, d > 0, d < 2.5 { sp.gehoert += d }
        sp.pos = currentTime
        statSpur = sp
    }
    /// Kennung fuer vorgepufferte Songs: videoId, "navi-<id>" oder "-" (Server schlaegt nach)
    private var prebufKeyFor: [String: String] = [:]

    /// Hoerprotokoll (16.11.2026, AUFTRAG K0): Beim Start eines Songs festhalten, was laeuft —
    /// fuer JEDE Quelle. Vorher wurde nur der Stream-Weg erfasst; Songs aus dem Vorpuffer, offline
    /// und von Navidrome fehlten im Protokoll.
    private func statBegin(_ track: Track, key: String) {
        statVid = key.isEmpty ? "-" : key
        statTrack = track
        statSent = false
        statCtxName = ctxName; statCtxURI = ctxURI; statSource = source
        // Spur bei jedem Song (seit 19.12.2026 abends), Anlass: weiter / zurueck / auto (voriger lief zu Ende) / wahl
        let anlass = spurGrund
        statSpur = SpurRec(ev: [["s", 0.0, 0.0, ["weiter", "zurueck", "auto"].contains(anlass) ? anlass : "wahl"]])
        spurWechsel = nil
        statPlan = laufSitzung != nil ? (laufPlaene[track.uri] ?? "") : ""
        let sitzung = AVAudioSession.sharedInstance()
        statLaut = (Double(sitzung.outputVolume) * 100).rounded() / 100
        statAusgabe = sitzung.currentRoute.outputs.first.map { $0.portType.rawValue + ":" + $0.portName } ?? ""
    }
    private static func statKey(videoId: String?, navidromeId: String?) -> String {
        if let v = videoId, !v.isEmpty { return v }
        if let n = navidromeId, !n.isEmpty { return "navi-" + n }
        return "-"
    }

    private func diag(_ ev: String, _ info: String) {
        Task { await api.bgLog(ev, info) }
    }

    // MARK: - Qualität messen
    // Je Song: Zeit vom Antippen (oder automatischen Weiterschalten) bis zum ersten Ton, Songs ohne Ton mit Grund
    // (Fehler, oder nach 5 s noch still, als der nächste kam; spätestens nach 30 s) und Wiedergabefehler.
    // Gesammelt alle 15 s an /api/qualitaet, höchstens 400 Meldungen je App-Start. Auswertung: Seite „Probleme“.
    private struct QualMessung {
        let uri: String, name: String, artist: String, t0: Date, auto: Bool
        var fehler = "", done = false
    }
    private var qual: QualMessung?
    private var qualQueue: [[String: Any]] = []
    private var qualGesamt = 0
    private var qualNaechsterAuto = false
    private var qualSendet = false

    private func qualPush(_ e: [String: Any]) {
        guard qualGesamt < 400 else { return }
        qualGesamt += 1
        var e = e
        e["ts"] = Int(Date().timeIntervalSince1970)
        qualQueue.append(e)
        guard !qualSendet else { return }
        qualSendet = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            guard let self else { return }
            let evs = Array(self.qualQueue.prefix(50))
            self.qualQueue.removeFirst(evs.count)
            self.qualSendet = false
            await self.api.postQualitaet(evs)
        }
    }
    private func qualStart(_ t: Track) {
        let auto = qualNaechsterAuto
        qualNaechsterAuto = false
        if let q = qual, !q.done, q.uri == t.uri { return }     // neuer Versuch desselben Songs: gleiche Messung
        qualEnde()
        qual = QualMessung(uri: t.uri, name: t.name, artist: t.artist, t0: Date(), auto: auto)
        let uri = t.uri
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            guard let self, let q = self.qual, q.uri == uri, !q.done else { return }
            self.qualEnde()
        }
    }
    private func qualEnde() {
        guard var q = qual, !q.done else { return }
        q.done = true
        qual = q
        let ms = Int(Date().timeIntervalSince(q.t0) * 1000)
        guard !q.fehler.isEmpty || (ms >= 5000 && wantPlay) else { return }
        qualPush(["art": "fehlstart", "uri": q.uri, "name": q.name, "artist": q.artist, "ms": ms, "auto": q.auto,
                  "grund": q.fehler.isEmpty ? "kein Ton nach \(ms / 1000) s" : q.fehler])
    }
    private func qualFehler(_ grund: String) {
        guard var q = qual, !q.done else { return }
        q.fehler = grund
        qual = q
    }
    private func qualTon(_ p: AVPlayer) {
        guard p === player, p.timeControlStatus == .playing, !isRadio, var q = qual, !q.done else { return }
        q.done = true
        qual = q
        qualPush(["art": "start", "uri": q.uri, "ms": Int(Date().timeIntervalSince(q.t0) * 1000),
                  "auto": q.auto, "quelle": source])
    }
    private func trackDiag(_ t: Track?) -> String {
        guard let t else { return "track=nil" }
        let uri = t.uri.split(separator: ":").last.map(String.init) ?? t.uri
        return "idx=\(index)/\(queue.count) mode=\(repeatMode) shuffle=\(shuffle) src=\(source) uri=\(uri) name=\(t.artist) - \(t.name) trackDur=\(Int(t.durationSec)) known=\(Int(knownDuration(for: t))) metaDur=\(Int(metaDur))"
    }

    // MARK: - Tracks
    func play(tracks: [Track], startAt i: Int = 0, contextName: String = "", contextURI: String = "") {
        guard !tracks.isEmpty else { return }
        stopAutoplay()
        isRadio = false; radioNowPlaying = ""
        ctxName = contextName; ctxURI = contextURI
        original = tracks
        manualQueue = []
        let start = max(0, min(i, tracks.count - 1))
        if shuffle && tracks.count > 1 {
            queue = fisherYates(tracks, anchor: tracks[start])   // geklickter Track als Anker vorne
            index = 0
        } else {
            queue = tracks
            index = start
        }
        loadCurrent(autoplay: true)
    }

    /// Playlist umsortiert (Ziehen und Ablegen): Läuft sie gerade ohne Shuffle, kommt als Nächstes der Song,
    /// der jetzt darunter steht. Mit Shuffle bleibt die gemischte Reihenfolge.
    func playlistUmsortiert(uri: String, tracks: [Track]) {
        guard !uri.isEmpty, ctxURI == uri, !isRadio, original.count == tracks.count else { return }
        original = tracks
        guard !shuffle, queue.count == tracks.count, queue.indices.contains(index) else { return }
        let cur = queue[index]
        queue = tracks
        if let ni = tracks.firstIndex(where: { $0.id == cur.id }) { index = ni }
    }

    // MARK: - Live-Konzerte
    // Ein Konzert ist eine Audiodatei, jeder Song darin ein eigener Queue-Eintrag
    // (Track.liveRange). Liegen mehrere Songs desselben Konzerts in der Queue, zeigt
    // die Timeline das ganze Konzert mit Marken. Ein einzelner Song in einer Playlist
    // verhaelt sich dagegen wie ein normaler Titel.
    @Published private(set) var liveMarks: [Double] = []     // Songanfaenge in Sekunden
    private var live: LiveInfo?
    private var liveStart = 0.0
    private var liveEnd = 0.0
    private var liveConcert = false
    private var liveSeeks = 0                                // laufende Spruenge: Position ist dann kein Songende
    private var liveOffset: Double { liveConcert ? 0 : liveStart }
    /// Live-Set (Auto-DJ, 27.12.2026): Der Server mischt eine gedachte, 3 Stunden lange Datei erst beim Abspielen.
    /// Das Ende des laufenden Songs kann sich noch verschieben: hier das neue Ende je „vid:start“.
    private var liveEnden: [String: Double] = [:]
    private var liveEinzeln: Bool { live?.einzeln == true }
    /// Songanfang in der langen Datei (für andere Geräte), 0 bei allem anderen
    var setBeginn: Double { liveEinzeln ? liveStart : 0 }
    private func bereich(_ t: Track) -> (vid: String, start: Double, end: Double)? {
        guard var r = t.liveRange else { return nil }
        if let e = liveEnden["\(r.vid):\(Int(r.start))"], e > r.start { r.end = e }
        return r
    }
    private var liveDuration: Double { liveConcert ? Double(live?.total ?? 0) : liveEnd - liveStart }

    private func clearLive() {
        live = nil; liveStart = 0; liveEnd = 0; liveConcert = false
        if !liveMarks.isEmpty { liveMarks = [] }
    }
    private func liveCount(_ vid: String) -> Int { queue.filter { $0.liveRange?.vid == vid }.count }
    /// Nach der Stream-Antwort: Konzert-Zustand setzen; ein ganzes Konzert aus den
    /// Funden wird dabei in der Queue durch seine einzelnen Songs ersetzt.
    private func applyLive(_ info: LiveInfo?, tracks: [Track]?) {
        guard let info else { clearLive(); return }
        if let tracks, !tracks.isEmpty, queue.indices.contains(index) {
            queue.replaceSubrange(index...index, with: tracks)
            original = queue
        }
        live = info
        liveStart = Double(info.start); liveEnd = Double(info.end)
        liveConcert = info.einzeln != true && liveCount(info.vid) > 1
        liveMarks = liveConcert ? info.chapters.dropFirst().map { Double($0.start) } : []
        metaDur = liveDuration
        duration = liveDuration
        // Übernahme/Fortsetzen mitten in einem DJ-Set: an die genaue Stelle, sonst an den Songanfang
        let genau = info.vid.hasPrefix("dj-set-") && pendingSeek > liveStart && pendingSeek < liveEnd
        if liveStart > 0, !genau { pendingSeek = liveStart }
        if let c = current {
            updateNowPlaying(title: c.name, artist: c.artist, album: c.album, dur: duration, art: c.image, live: false)
        }
    }
    private func setLiveWindow(_ r: (vid: String, start: Double, end: Double)) {
        liveStart = r.start; liveEnd = r.end
        liveConcert = !liveEinzeln && liveCount(r.vid) > 1
        duration = liveDuration
        if let c = current {
            updateNowPlaying(title: c.name, artist: c.artist, album: c.album, dur: duration, art: c.image, live: false)
        }
        persistSnapshot()
    }
    /// Naechster Song im selben Konzert: nur springen, die Datei laeuft weiter.
    private func jumpInConcert(_ r: (vid: String, start: Double, end: Double), autoplay: Bool) {
        setLiveWindow(r)
        let pos = CMTimeGetSeconds(player.currentTime())
        if !pos.isFinite || abs(pos - r.start) > 1.5 { seekFile(r.start) }
        if autoplay { wantPlay = true; player.play(); isPlaying = true; updateRate() }
        prefetchUpcoming()
    }
    /// Songende: weiter oder - bei "In Reihe spielen" - denselben Song wiederholen.
    private func checkLiveWindow(_ pos: Double) {
        guard live != nil, !loading, isPlaying, liveSeeks == 0 else { return }
        if repeatMode == .one {
            if pos >= liveEnd - 0.4 || pos < liveStart - 1 { seekFile(liveStart) }
            return
        }
        if pos >= liveEnd - 0.4 { next(auto: true) }
    }
    /// Auf der Timeline in einen anderen Song gezogen: Titel und Songgrenzen nachziehen.
    private func syncLiveToPosition(_ pos: Double) {
        guard liveConcert, let vid = live?.vid, pos < liveStart || pos >= liveEnd else { return }
        let hit = queue.firstIndex {
            guard let r = bereich($0), r.vid == vid else { return false }
            return pos >= r.start && pos < r.end
        }
        guard let i = hit, let r = bereich(queue[i]) else { return }
        index = i
        setLiveWindow(r)
        prefetchUpcoming()
    }

    // MARK: - Suche + Shuffle: Spotifys eigene Folge
    // Der gewaehlte Song startet sofort, dahinter kommt Spotifys Station in der
    // gelieferten Reihenfolge. Nur noch 10 Songs uebrig -> naechste Liste holen.
    private static let autoplayRefillAt = 10
    private static let autoplayHistoryMax = 350   // wie am Server, siehe /api/autoplay/next
    private var autoplaySeed: String?
    private var autoplayFallback: [Track] = []
    private var autoplayRetryAt = Date.distantPast
    private var autoplayTask: Task<Void, Never>?
    private var autoplayGen = 0
    private var autoplayWaiting = false

    func playFromSearch(_ t: Track, in list: [Track], at i: Int, context: String) {
        guard shuffle, t.isLocal || t.uri.hasPrefix("spotify:track:") else {
            play(tracks: list, startAt: i, contextName: context, contextURI: "")
            return
        }
        play(tracks: [t], contextName: context, contextURI: "")
        autoplayFallback = list
        guard t.isLocal else {
            autoplaySeed = t.uri
            _ = startAutoplayFill()
            return
        }
        // Der Server-Song laeuft, die Folge kommt vom passenden Spotify-Song.
        let gen = autoplayGen
        Task {
            let seed = await api.autoplaySeed(name: t.name, artist: t.artist)
            guard gen == autoplayGen else { return }
            if let seed {
                autoplaySeed = seed
                _ = startAutoplayFill()
            } else {
                fallBackToSearchShuffle()
            }
        }
    }
    private func stopAutoplay() {
        laufSitzung = nil
        laufGruende = [:]
        laufPlaene = [:]
        laufModus = nil
        autoplaySeed = nil
        autoplayFallback = []
        autoplayRetryAt = .distantPast
        autoplayTask = nil
        autoplayGen += 1
        autoplayWaiting = false
    }
    /// Laufendes Nachladen oder neu gestartetes; nil in der Wartezeit nach einem Fehlschlag.
    private func startAutoplayFill() -> Task<Void, Never>? {
        if let running = autoplayTask { return running }
        guard autoplaySeed != nil || laufSitzung != nil, Date() >= autoplayRetryAt else { return nil }
        let t = Task { if laufSitzung != nil { await fillLauf() } else { await fillAutoplay() } }
        autoplayTask = t
        return t
    }
    private func fillAutoplay() async {
        guard let seed = autoplaySeed else { return }
        let gen = autoplayGen
        let known = queue.suffix(Self.autoplayHistoryMax).map { $0.uri }
        let got = await api.autoplayNext(seed: seed, played: known)
        guard gen == autoplayGen else { return }
        autoplayTask = nil
        let seen = Set(known)
        let fresh = (got ?? []).filter { !$0.uri.isEmpty && !seen.contains($0.uri) }
        guard !fresh.isEmpty else {
            autoplayRetryAt = Date().addingTimeInterval(30)
            if queue.count == 1 { fallBackToSearchShuffle() }
            return
        }
        queue.append(contentsOf: fresh)
        original = queue
        persistSnapshot()
        prefetchUpcoming()
        Task {
            // bulk-lookup nimmt 30 Songs je Aufruf, Spotify liefert bis zu 50.
            var i = 0
            while i < fresh.count {
                await api.prewarmPlaylist(Array(fresh[i..<min(i + 30, fresh.count)]))
                i += 30
            }
        }
    }
    // MARK: - Einfach hören (Knopf „Keine Ahnung, was du hören sollst?“, Server-Wiki `einfach-hoeren`)
    // Der Server plant Blöcke von 10 Songs und lernt aus dem Hörprotokoll (Kontext „lauf“).
    // Nachschub läuft über denselben Weg wie Suche+Shuffle (startAutoplayFill).
    private static let laufRefillAt = 2
    static let laufName = "Einfach hören"
    static let entName = "Nur Neues"
    static let houseName = "House & Dance"
    static let chartsName = "Charts"
    /// „Für dich“ (19.12.2026): Song für Song neu geplant, jede Reaktion zählt sofort (Server-Wiki `einfach-hoeren` 13)
    static let fdName = "Für dich"
    @Published private(set) var laufSitzung: String?
    /// nil = Einfach hören, "entdecker" = Nur Neues (eigene Endpunkte /api/entdecker/…, Kontext „entdecker“),
    /// "house" = House & Dance (/api/house/…, Kontext „house“, seit 13.12.2026)
    @Published private(set) var laufModus: String?
    var laufAnzeigeName: String { laufModus == "entdecker" ? Self.entName : laufModus == "house" ? Self.houseName
                                  : laufModus == "charts" ? Self.chartsName : laufModus == "fuerdich" ? Self.fdName : Self.laufName }
    /// eigener Vorrat (Nur Neues oder House & Dance): kein „Nie um diese Zeit“
    var laufIstEntdecker: Bool { laufSitzung != nil && ["entdecker", "house", "charts", "fuerdich"].contains(laufModus ?? "") }
    @Published private(set) var laufGruende: [String: String] = [:]
    /// Neuer Song (Einfach hören & Co.) zu 60 % gehört und noch nicht geliked: Herz anbieten. Der Mini-Player
    /// zeigt dann ein pulsierendes Herz, im großen Player pulsiert das vorhandene. Ersetzt seit 19.12.2026 die
    /// Rückfrage „Behalten?“ am Songende (Max: ungeeignet).
    func herzAngebot(zeit: Double, dauer: Double) -> Bool {
        guard laufNeu, let c = current, LikeStore.canLike(c), dauer > 0, zeit >= 0.6 * dauer else { return false }
        return LikeStore.shared.isKnown(c) && !LikeStore.shared.isLiked(c)
    }
    var laufGrund: String? {
        guard laufSitzung != nil, let c = current else { return nil }
        return laufGruende[c.uri]
    }
    /// Song, den Einfach hören als neu für dich dazugenommen hat. Der Server beginnt den Grund
    /// dann immer mit „neu“ („neu, ähnlich wie …“, „neu, vom Album …“), sonst nie.
    var laufNeu: Bool { laufGrund?.hasPrefix("neu") ?? false }

    /// Startet Einfach hören (modus nil), Nur Neues ("entdecker") oder House & Dance ("house"). Gibt eine Fehlermeldung zurück oder nil.
    func startLauf(modus: String? = nil) async -> String? {
        // Unterbrochen: beim selben Song weiter statt einer neuen Abfolge (Max 12.12.2026). Noch geladen und nur
        // pausiert: einfach weiterspielen. Sonst sucht der Server die Stelle. Läuft der Modus gerade, gibt es wie
        // bisher eine neue Abfolge.
        let gleich = laufSitzung != nil && laufModus == modus && current != nil
        if gleich && !isPlaying {
            let d = metaDur > 0 ? metaDur : duration          // Meta-Länge zuerst (AVPlayer meldet teils das Doppelte)
            if d > 0, d - currentTime < 10 { next() } else { resume() }   // fast zu Ende: gleich der nächste
            return nil
        }
        let r = await api.lauf("start", ["neu": gleich && isPlaying, "live": modus == "house"], modus: modus)
        guard let a = r.antwort, a.ok, let s = a.sitzung, let tr = a.tracks, !tr.isEmpty else {
            if r.status == 409 {
                return modus == "entdecker" ? "Ich suche gerade neue Songs für dich. In ein paar Minuten nochmal versuchen."
                     : modus == "house" ? "Ich suche gerade House und Dance für dich. In ein paar Minuten nochmal versuchen."
                     : modus == "charts" ? "Die Charts werden gerade gesammelt. Versuch es später nochmal."
                                        : "Dein Geschmack wird gerade zum ersten Mal ausgewertet. Gleich nochmal versuchen."
            }
            return r.antwort?.error ?? (r.status == 0 ? "Server nicht erreichbar" : "Gerade nichts gefunden")
        }
        stopAutoplay()
        isRadio = false; radioNowPlaying = ""
        laufModus = modus
        ctxName = laufAnzeigeName; ctxURI = modus ?? "lauf"
        original = tr
        manualQueue = []
        queue = tr          // Reihenfolge plant der Server, Shuffle ändert daran nichts
        index = 0
        laufSitzung = s
        laufGruende = r.gruende
        laufPlaene = r.plaene
        if a.fortsetzen == true, let p = a.pos, p > 2 { handoffPosition = p }   // Seek, sobald der Player bereit ist
        loadCurrent(autoplay: true)
        return nil
    }
    private func fillLauf() async {
        guard let s = laufSitzung else { return }
        let gen = autoplayGen
        // „Für dich“ plant bei jeder Anfrage alles nach dem nächsten Song neu (Antwort mit „ersetzen“)
        let r = await api.lauf("next", ["sitzung": s, "aktuell": current?.uri ?? ""], modus: laufModus)
        guard gen == autoplayGen else { return }
        autoplayTask = nil
        guard let a = r.antwort, a.ok else {
            autoplayRetryAt = Date().addingTimeInterval(30)
            return
        }
        // Leere Antwort: nicht sofort neu fragen (03.12.2026 fragte das Programm ~20-mal je Sekunde)
        if (a.tracks ?? []).isEmpty { autoplayRetryAt = Date().addingTimeInterval(120) }
        setAktuell(a.aktuell)
        laufAnhaengen(a.tracks ?? [], gruende: r.gruende, plaene: r.plaene, ersetzen: a.ersetzen == true && !(a.tracks ?? []).isEmpty)
        // Findet der Server gerade nicht genug Songs, nicht sofort wieder fragen
        if queue.count - 1 - index <= Self.laufRefillAt { autoplayRetryAt = max(autoplayRetryAt, Date().addingTimeInterval(20)) }
    }

    // MARK: Live-Set (Auto-DJ im Knopf „House & Dance“)
    // Der Server entscheidet Song für Song. Jede Reaktion bringt einen neuen Plan, siehe Server-Wiki `playback`.
    private var setLive: Bool { laufSitzung != nil && laufModus == "house" && liveEinzeln }
    private var setWegLaeuft = false
    private var setStumm = false
    /// Der laufende Song hat durch den neuen Plan ein anderes Ende bekommen.
    private func setAktuell(_ t: Track?) {
        guard let n = t?.liveRange, let c = current?.liveRange, n.vid == c.vid, n.start == c.start else { return }
        liveEnden["\(n.vid):\(Int(n.start))"] = n.end
        guard live?.vid == n.vid, liveStart == n.start, liveEnd != n.end else { return }
        liveEnd = n.end
        metaDur = liveDuration; duration = liveDuration
        if let c = current { updateNowPlaying(title: c.name, artist: c.artist, album: c.album, dur: duration, art: c.image, live: false) }
    }
    /// Herz im Live-Set: gespeichert wird der Song wie immer, der Plan richtet sich zusätzlich danach.
    func setHerz(_ t: Track, an: Bool) {
        guard setLive, t.istDjSet, let s = laufSitzung else { return }
        let gen = autoplayGen
        Task {
            let r = await api.lauf("feedback", ["sitzung": s, "uri": t.uri, "aktion": an ? "herz" : "neutral"], modus: laufModus)
            guard gen == autoplayGen, let a = r.antwort, a.ok, a.ersetzen == true else { return }
            setAktuell(a.aktuell)
            laufAnhaengen(a.tracks ?? [], gruende: r.gruende, plaene: r.plaene, ersetzen: true)
        }
    }
    /// Von einem anderen Gerät übernommen: Nachschub und Reaktionen laufen hier weiter.
    func setUebernehmen() {
        guard let t = current, t.istDjSet, let vid = t.liveRange?.vid else { return }
        laufModus = "house"; laufSitzung = vid
        ctxName = laufAnzeigeName; ctxURI = "house"
    }
    /// Weggedrückt: Der Server sucht passend zur Reaktion einen anderen Song, der sofort beginnt. Der alte blendet
    /// währenddessen aus. Antwortet der Server nicht binnen 2,5 s, kommt einfach der nächste geplante.
    private func setWeiter() {
        guard !setWegLaeuft, let s = laufSitzung, let c = current else { return }
        setWegLaeuft = true
        let gen = autoplayGen, stelle = currentTime + liveOffset, i = index
        let blende = Task {
            for k in 1...7 where !Task.isCancelled {
                player.volume = 1 - Float(k) / 7
                try? await Task.sleep(nanoseconds: 35_000_000)
            }
        }
        Task {
            let anfrage = Task { await api.lauf("weiter", ["sitzung": s, "uri": c.uri, "pos": stelle], modus: "house") }
            let frist = Task { try? await Task.sleep(nanoseconds: 2_500_000_000); if !Task.isCancelled { anfrage.cancel() } }
            let r = await anfrage.value
            frist.cancel(); blende.cancel()
            setWegLaeuft = false
            guard gen == autoplayGen, index == i, current?.uri == c.uri else { player.volume = 1; return }
            if let a = r.antwort, a.ok, let n = a.aktuell {
                if let e = a.vorher_ende, let b = c.liveRange { liveEnden["\(b.vid):\(Int(b.start))"] = e }
                laufGruende.merge(r.gruende) { _, neu in neu }
                laufPlaene.merge(r.plaene) { _, neu in neu }
                queue = Array(queue[...i]) + [n] + (a.tracks ?? [])
                original = queue
            }
            setStumm = true          // Ton erst wieder auf, wenn der Sprung geschafft ist (seekFile)
            next(direkt: true)
            if liveSeeks == 0 { player.volume = 1; setStumm = false }
        }
    }
    private func laufAnhaengen(_ tr: [Track], gruende: [String: String], plaene: [String: String] = [:], ersetzen: Bool) {
        laufGruende.merge(gruende) { _, neu in neu }
        laufPlaene.merge(plaene) { _, neu in neu }
        if ersetzen, queue.indices.contains(index) { queue = Array(queue[...index]) }
        // Live-Set: derselbe Song kann mit anderem Ende wiederkommen, darum zählt nur Datei + Anfang
        func schluessel(_ t: Track) -> String { t.istDjSet ? t.uri.split(separator: ":").prefix(3).joined(separator: ":") : t.uri }
        let seen = Set(queue.map(schluessel))
        let fresh = tr.filter { !$0.uri.isEmpty && !seen.contains(schluessel($0)) }
        guard !fresh.isEmpty else { return }
        queue.append(contentsOf: fresh)
        original = queue
        persistSnapshot()
        prefetchUpcoming()
    }
    /// „Mehr/Weniger davon“ (AUFTRAG 5.6) nur bei Songs aus Entdecken-Mixen (mix:…) und Empfehlungen
    var vorliebenMoeglich: Bool {
        guard let c = current, !c.uri.isEmpty, !c.artist.isEmpty, !isRadio else { return false }
        return ctxURI.hasPrefix("mix:") || ctxName == "Empfehlungen"
    }

    /// „mehr“, „weniger“ oder „nie_zeit“ für den laufenden Song
    func laufFeedback(_ aktion: String) async {
        guard let s = laufSitzung, let c = current, c.uri.hasPrefix("spotify:track:") || c.istDjSet else { return }
        let gen = autoplayGen
        let r = await api.lauf("feedback", ["sitzung": s, "uri": c.uri, "aktion": aktion, "aktuell": c.uri], modus: laufModus)
        guard gen == autoplayGen, let a = r.antwort, a.ok else { return }
        setAktuell(a.aktuell)
        if a.ersetzen == true { laufAnhaengen(a.tracks ?? [], gruende: r.gruende, plaene: r.plaene, ersetzen: true) }
        if aktion != "mehr", current?.uri == c.uri { next() }
    }

    /// Spotify liefert gar nichts: wie bisher mit den gemischten Suchtreffern weiter.
    private func fallBackToSearchShuffle() {
        let list = autoplayFallback
        autoplaySeed = nil
        guard let cur = current, list.count > 1 else { return }
        original = list
        queue = fisherYates(list, anchor: cur)
        index = 0
        persistSnapshot()
        prefetchUpcoming()
    }

    func replaceQueueKeepingCurrent(with tracks: [Track], contextName: String = "", contextURI: String = "") {
        guard !tracks.isEmpty, !isRadio, let cur = current else { return }
        stopAutoplay()
        ctxName = contextName; ctxURI = contextURI
        let rest = tracks.filter { $0.uri != cur.uri }
        original = [cur] + rest
        queue = [cur] + rest
        index = 0
        manualQueue = []
        persistSnapshot()
        prefetchUpcoming()
    }

    func toggle() {
        if primedNotLoaded { loadCurrent(autoplay: true); return }
        isPlaying ? pause() : resume()
    }
    func resume() {
        if primedNotLoaded && !isRadio { loadCurrent(autoplay: true); return }
        if spurLetzte == "p" { spurEv(["w", spurRel, Self.r1(currentTime)]) }
        wantPlay = true
        startOutput()
        isPlaying = true; updateRate()
    }
    /// Spielt los, ohne erst Vorrat anzusammeln. Reisst der Vorrat ab, puffert AVPlayer von selbst.
    /// Radio braucht diesen Vorrat, dort bleibt es beim normalen play().
    private func startOutput() {
        if isRadio { player.play() } else { player.playImmediately(atRate: Float(playbackRate)) }
    }
    func pause() {
        if statSpur != nil, spurLetzte != "p" { spurEv(["p", spurRel, Self.r1(currentTime)]) }
        wantPlay = false; player.pause(); isPlaying = false; updateBuffering(); updateRate()
    }

    /// Gesamten Player wiederherstellen (ganze Queue, Mini-Player sofort da).
    func restoreLast() {
        restoreMode()
        guard !hasContent,
              let d = UserDefaults.standard.data(forKey: "playerSnap_\(profileScope)"),
              let snap = try? JSONDecoder().decode(PlayerSnapshot.self, from: d),
              !snap.tracks.isEmpty else { return }
        isRadio = false; radioNowPlaying = ""
        queue = snap.tracks
        original = snap.original ?? snap.tracks
        manualQueue = []
        index = min(max(0, snap.index), snap.tracks.count - 1)
        autoplaySeed = snap.autoplaySeed
        laufSitzung = snap.laufSitzung
        laufGruende = snap.laufGruende ?? [:]
        laufModus = snap.laufSitzung == nil ? nil : snap.laufModus
        if laufSitzung != nil { ctxName = laufAnzeigeName; ctxURI = laufModus ?? "lauf" }
        let t = queue[index]
        currentTime = 0; duration = t.durationSec; source = ""; isPlaying = false
        primedNotLoaded = true
        updateNowPlaying(title: t.name, artist: t.artist, album: t.album, dur: t.durationSec, art: t.image, live: false)
        source = UserDefaults.standard.string(forKey: "lastSource_\(profileScope)") ?? ""
    }
    private static let snapshotQueue = DispatchQueue(label: "discover.snapshot", qos: .utility)
    /// Vor dem Beenden fuer ein App-Update: Song melden, anhalten, Warteschlange sofort sichern.
    func prepareForExit() {
        spurMerk("zu")
        flushPlayStats(completed: false)
        pause()
        guard !isRadio, !queue.isEmpty else { return }
        let snap = PlayerSnapshot(tracks: queue, index: index, original: original, autoplaySeed: autoplaySeed,
                                  laufSitzung: laufSitzung, laufGruende: laufSitzung == nil ? nil : laufGruende,
                                  laufModus: laufSitzung == nil ? nil : laufModus)
        if let d = try? JSONEncoder().encode(snap) {
            UserDefaults.standard.set(d, forKey: "playerSnap_\(profileScope)")
        }
        UserDefaults.standard.synchronize()
    }
    private func persistSnapshot() {
        guard !isRadio, !queue.isEmpty else { return }
        // Grosse Warteschlangen zu kodieren kostet Zeit: nicht beim Knopfdruck im Main-Thread
        let snap = PlayerSnapshot(tracks: queue, index: index, original: original, autoplaySeed: autoplaySeed,
                                  laufSitzung: laufSitzung, laufGruende: laufSitzung == nil ? nil : laufGruende,
                                  laufModus: laufSitzung == nil ? nil : laufModus)
        let key = "playerSnap_\(profileScope)"
        Self.snapshotQueue.async {
            if let d = try? JSONEncoder().encode(snap) { UserDefaults.standard.set(d, forKey: key) }
        }
    }
    // Play-Modi (Shuffle/Repeat) serverseitig sichern/laden — wie PWA
    private func saveMode() { Task { await api.savePlaymode(shuffle: shuffle, mode: repeatMode) } }
    func restoreMode() {
        Task {
            let m = await api.playmode(); shuffle = m.shuffle; repeatMode = m.mode
            if let s = try? await api.settings() {
                prebufferCount = s.prebuffer_count ?? 0
                UserDefaults.standard.set(prebufferCount, forKey: "prebufferCount")
            }
        }
    }

    // MARK: - Sleep-Timer (Deadline-basiert -> wird im Time-Observer geprueft und
    // feuert dadurch auch bei gesperrtem Bildschirm zuverlaessig, anders als ein
    // Main-Runloop-Timer. Mit sanftem Fade-out in den letzten Sekunden.)
    func setSleep(minutes: Int) {
        cancelSleep()
        guard minutes > 0 else { return }
        sleepDeadline = Date().addingTimeInterval(Double(minutes) * 60)
        sleepRemaining = minutes * 60
    }
    func setSleepEndOfTrack() { cancelSleep(); sleepAtEnd = true }
    func cancelSleep() {
        sleepDeadline = nil
        sleepRemaining = 0
        sleepAtEnd = false
        player.volume = 1.0
    }
    /// Sanftes Aus-/Einblenden an den Track-Grenzen (Fade-Transition). Wird vom
    /// Time-Observer aufgerufen, laeuft so auch bei gesperrtem Bildschirm.
    /// Laeuft VOR checkSleep -> der Sleep-Fade behaelt im Zweifel die Oberhand.
    private func applyFade() {
        guard uebergang != "aus", !isRadio, live == nil else { return }
        if crossfading {
            // Übergang läuft: Lautstärken aus der Restzeit des AUSGEHENDEN (aktiven) Tracks ableiten
            // -> funktioniert auch im Hintergrund. Gleich laut gemischt (sin/cos).
            let remaining = max(0, xfEnde - currentTime)
            if xfDauer < 0.5 {
                player.volume = 0; idlePlayer.volume = 1          // lückenlos: sofort ganz umschalten
            } else {
                let k = max(0, min(1, 1 - remaining / xfDauer))
                player.volume = Float(cos(k * .pi / 2))
                idlePlayer.volume = Float(sin(k * .pi / 2))
            }
            if remaining <= 0.05 { next(auto: true) }            // Stille am Ende nicht abwarten
            return
        }
        // Nicht am Ueberblenden -> aktiver Track immer voll (KEIN Fade-in beim Start;
        // das verhinderte sonst bei duration-losen Tracks das Hochziehen -> stumm).
        if player.volume < 1 { player.volume = 1 }
        // Übergang vorbereiten und auslösen, wenn das Ende naht (nur einfache Fälle: manuelle Queue oder
        // nächster Queue-Track; am Playlist-Ende normaler Schnitt).
        guard isPlaying, duration > 0, repeatMode != .one, let nt = peekNext(), nt.liveRange == nil,
              let cur = current, !nt.uri.isEmpty else { return }
        let key = cur.uri + ">" + nt.uri
        if duration - currentTime <= 25, xfPlan?.key != key, xfPlanLaedt != key {
            xfPlanLaedt = key
            let art = uebergang, sek = Double(crossfadeSeconds)
            Task {
                let r = await api.uebergang(a: cur.uri, b: nt.uri)
                guard self.xfPlanLaedt == key else { return }
                self.xfPlanLaedt = ""
                // Ohne Server: Überblenden nach Einstellung, lückenlos kurz
                self.xfPlan = r?.plan ?? (r == nil && art != "aus"
                    ? UebergangPlan(key: key, ueberlapp: art == "lueckenlos" ? 0.15 : sek, aStill: 0, bAb: 0, grund: "ohne Server")
                    : nil)
            }
            return
        }
        guard let plan = xfPlan, plan.key == key, xfStartTask == nil else { return }
        let ende = max(1, duration - plan.aStill)
        let cf = max(0.1, min(plan.ueberlapp, ende * 0.4))
        let remaining = ende - currentTime
        // Der Takt hier ist 0,5 s: Start genau auf die Sekunde per Wecker
        guard remaining > 0.1, remaining <= cf + 0.6 else { return }
        let warte = max(0, (remaining - cf) / max(0.25, playbackRate))
        let los = Date()
        xfVorab = nil
        xfStartTask = Task { [weak self] in
            // Klang (EQ, Lautstärke) vorher bauen, sonst startet der Song zu laut oder zu leise und springt danach
            if let self, let local = self.localOrPrebuffered(nt) {
                let item = self.makeItem(local)
                item.audioMix = await self.klangMix(for: item, uri: nt.uri)
                self.xfVorab = (nt.uri, item)
            }
            let rest = max(0, warte - Date().timeIntervalSince(los))
            try? await Task.sleep(nanoseconds: UInt64(rest * 1_000_000_000))
            guard let self else { return }
            self.xfStartTask = nil
            guard !Task.isCancelled, !self.crossfading, self.isPlaying, self.current?.uri == cur.uri,
                  self.peekNext()?.uri == nt.uri else { return }
            self.xfDauer = cf; self.xfEnde = ende
            self.diag("uebergang", "\(plan.grund) überlappung=\(String(format: "%.2f", cf)) b_ab=\(plan.bAb)")
            self.beginCrossfade(to: nt, bAb: plan.bAb)
        }
    }

    private func peekNext() -> Track? {
        if !manualQueue.isEmpty { return manualQueue.first }
        if !queue.isEmpty, index < queue.count - 1 { return queue[index + 1] }
        return nil
    }

    /// Startet den eingehenden Track leise auf dem Idle-Player; applyFade blendet dann ueber.
    /// `bAb`: Stille am Anfang überspringen. Lückenlos (xfDauer < 0,5): sofort voll, der alte stumm.
    private func beginCrossfade(to nt: Track, bAb: Double = 0) {
        crossfading = true
        xfTarget = nt
        let b = idlePlayer
        let sofort = xfDauer < 0.5
        b.volume = sofort ? 1 : 0
        if sofort { player.volume = 0 }
        let starte: (AVPlayerItem) -> Void = { item in
            b.replaceCurrentItem(with: item)
            if bAb > 0.3 { b.seek(to: CMTime(seconds: bAb, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }
            b.play()
        }
        // Lokal vorhanden (offline oder vorgepuffert)? -> sofort, kein Streamen.
        if let v = xfVorab, v.uri == nt.uri {
            xfVorab = nil
            starte(v.item)
            return
        }
        xfVorab = nil
        Task {
            do {
                let r = try await api.streamURL(for: nt)
                guard crossfading, xfTarget?.uri == nt.uri,
                      r.ok, let rel = r.url, let url = api.absoluteURL(rel) else { abortCrossfade(); return }
                if let d = r.duration, d > 0 { streamDurations[nt.uri] = Double(d) }
                prebufKeyFor[nt.uri] = Self.statKey(videoId: r.videoId, navidromeId: r.navidromeId)
                let item = makeItem(url)
                item.audioMix = await klangMix(for: item, uri: nt.uri)
                guard crossfading, xfTarget?.uri == nt.uri else { return }
                starte(item)
            } catch { abortCrossfade() }
        }
    }

    private func abortCrossfade() {
        xfStartTask?.cancel(); xfStartTask = nil; xfVorab = nil
        crossfading = false; xfTarget = nil
        idlePlayer.pause(); idlePlayer.replaceCurrentItem(with: nil); idlePlayer.volume = 1
        player.volume = 1
    }

    private var prebufDir: URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("prebuffer", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    private func prebufKey(_ uri: String) -> String {
        uri.map { ($0.isLetter || $0.isNumber) ? String($0) : "_" }.joined()
    }
    /// Lokale Datei fuer einen Track (Offline-Bibliothek ODER Prebuffer-Cache), falls da.
    private func localOrPrebuffered(_ t: Track) -> URL? {
        if let off = downloads?.localURL(for: t.uri), !failedOffline.contains(t.uri) { return off }
        if let pre = prebuf[t.uri], FileManager.default.fileExists(atPath: pre.path) { return pre }
        return nil
    }
    private func knownDuration(for t: Track?) -> Double {
        guard let t else { return 0 }
        return max(t.durationSec, streamDurations[t.uri] ?? 0)
    }
    /// Offline geladen, bevor es die Lautstärke-Angabe gab: einmal je Abspielen fragen, gilt ab dem nächsten Mal.
    private func pegelNachfragen(_ t: Track) {
        guard normalisieren, !PegelMerker.shared.kennt(t.uri), knownDuration(for: t) > 0 else { return }
        Task(priority: .utility) { _ = try? await api.streamURL(for: t) }     // merkt sich den Faktor selbst
    }
    private func backfillDurationIfNeeded(for t: Track) {
        guard knownDuration(for: t) <= 0 else { return }
        Task(priority: .userInitiated) {
            guard let r = try? await api.streamURL(for: t),
                  let d = r.duration, d > 0,
                  self.current?.uri == t.uri else { return }
            streamDurations[t.uri] = Double(d)
            metaDur = Double(d)
            duration = Double(d)
            diag("play_duration_backfill", "\(trackDiag(t)) respDur=\(d) video=\(r.videoId ?? "")")
            updateElapsed()
        }
    }
    /// Laedt die naechsten N Tracks (Offline-Buffer) als Temp-Dateien vor; raeumt
    /// nicht mehr benoetigte Eintraege weg.
    private func cancelPrebuffers(except keep: Set<String> = []) {
        for (uri, task) in prebufTasks where !keep.contains(uri) {
            task.cancel()
            prebufTasks[uri] = nil
            prebufBusy.remove(uri)
        }
    }
    private func prefetchUpcoming() {
        guard !isRadio else { return }
        if autoplaySeed != nil, queue.count - 1 - index <= Self.autoplayRefillAt { _ = startAutoplayFill() }
        if laufSitzung != nil, queue.count - 1 - index <= Self.laufRefillAt { _ = startAutoplayFill() }
        let warmCount = max(prebufferCount, 2)
        let upcomingForWarmup = Array(upNext.prefix(warmCount)).filter { !$0.uri.isEmpty }
        warmupServer(upcomingForWarmup, current: current)
        guard prebufferCount > 0 else {
            cancelPrebuffers(except: current.map { Set([$0.uri]) } ?? [])
            return
        }
        let upcoming = Array(upNext.prefix(prebufferCount)).filter { !$0.uri.isEmpty && $0.liveRange == nil }
        var keep = Set(upcoming.map { $0.uri })
        if let cur = current?.uri { keep.insert(cur) }      // laufende Datei nicht loeschen
        cancelPrebuffers(except: keep)
        for t in upcoming where prebuf[t.uri] == nil && !prebufBusy.contains(t.uri) {
            if downloads?.localURL(for: t.uri) != nil { continue }    // schon dauerhaft offline
            prebufBusy.insert(t.uri)
            prebufTasks[t.uri] = Task(priority: .background) { await prebufferOne(t) }
        }
    }
    private func prebufferOne(_ t: Track) async {
        defer { prebufBusy.remove(t.uri); prebufTasks[t.uri] = nil }
        guard let r = try? await api.streamURL(for: t), r.ok, let rel = r.url,
              let url = api.absoluteURL(rel) else { return }
        guard !Task.isCancelled else { return }
        if let d = r.duration, d > 0 { streamDurations[t.uri] = Double(d) }
        prebufKeyFor[t.uri] = Self.statKey(videoId: r.videoId, navidromeId: r.navidromeId)
        var req = URLRequest(url: url)
        if let pid = api.profileId { req.setValue(pid, forHTTPHeaderField: "X-Profile-Id") }
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15",
                     forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
              data.count > 1000 else { return }
        guard !Task.isCancelled else { return }
        let ext = prebufExt(mime: resp.mimeType, urlExt: resp.url?.pathExtension)
        let dest = prebufDir.appendingPathComponent(prebufKey(t.uri) + "." + ext)
        guard (try? data.write(to: dest)) != nil else { return }
        // Beim Abspielen soll die Lautstärke schon feststehen
        if normalisieren, r.source == "youtube", !PegelMerker.shared.kennt(t.uri) {
            await api.pegelHolen(uri: t.uri, videoId: r.videoId ?? "")
        }
        prebuf[t.uri] = dest
    }
    private func prebufExt(mime: String?, urlExt: String?) -> String {
        if let m = mime?.lowercased() {
            if m.contains("flac") { return "flac" }            // FEHLTE -> FLAC wurde als .m4a gespeichert = stumm
            if m.contains("mpeg") || m.contains("mp3") { return "mp3" }
            if m.contains("mp4") || m.contains("m4a") || m.contains("aac") { return "m4a" }
            if m.contains("aiff") || m.contains("aif") { return "aiff" }
            if m.contains("ogg") || m.contains("opus") { return "ogg" }
            if m.contains("wav") { return "wav" }
        }
        let p = (urlExt ?? "").lowercased()
        return ["m4a", "mp3", "aac", "mp4", "flac", "aiff", "aif", "ogg", "opus", "wav"].contains(p) ? p : "m4a"
    }
    private func warmupServer(_ tracks: [Track], current: Track? = nil) {
        guard !tracks.isEmpty || current != nil else { return }
        Task(priority: .utility) { await api.warmupTracks(tracks, current: current) }
    }

    /// Ueberblende abschliessen: Idle-Player (eingehend) wird aktiv, Queue-Status nachziehen.
    private func completeCrossfade() {
        guard crossfading else { return }
        // Eingehender Track noch nicht BEREIT (langsamer Stream)? -> normaler Schnitt,
        // statt zu einem ungepufferten Player zu wechseln (sonst Stutter/Haenger).
        guard let inItem = idlePlayer.currentItem, inItem.status == .readyToPlay else {
            crossfading = false; xfTarget = nil
            idlePlayer.pause(); idlePlayer.replaceCurrentItem(with: nil); idlePlayer.volume = 1
            player.volume = 1
            next(auto: true)
            return
        }
        crossfading = false
        let wasOffline = (xfTarget.map { downloads?.localURL(for: $0.uri) != nil && !failedOffline.contains($0.uri) }) ?? false
        xfTarget = nil
        // Queue-Status wie next() (nur die einfachen Faelle, die peekNext liefert)
        if !manualQueue.isEmpty {
            let inj = manualQueue.removeFirst()
            let at = min(index + 1, queue.count)
            queue.insert(inj, at: at); index = at
        } else if index < queue.count - 1 {
            index += 1
        }
        // Player tauschen: Idle (eingehend) -> aktiv
        detachTimeObserver(from: player)        // alter aktiver (ausgehend)
        let old = player
        activeIsA.toggle()                      // player = eingehender
        player.volume = 1
        addTimeObserver()                       // Observer auf neuen aktiven
        if let item = player.currentItem {
            attachItemObservers(item)
            if item.audioMix == nil { applyEQ(to: item) }     // sonst schon beim Start des Übergangs gesetzt
        }
        old.pause(); old.replaceCurrentItem(with: nil); old.volume = 1
        player.play()                                       // sicherstellen, dass der neue Player laeuft
        if !isRadio && playbackRate != 1.0 { player.rate = Float(playbackRate) }
        // UI/State auf den neuen Track ziehen
        primedNotLoaded = false
        source = wasOffline ? "offline" : ""
        if let t = current { statBegin(t, key: prebufKeyFor[t.uri] ?? "-") }   // Hoerprotokoll: neuer Song
        let pos = CMTimeGetSeconds(player.currentTime())
        currentTime = pos.isFinite ? pos : 0
        if let t = current {
            // Observer feuert beim schon-ready Crossfade-Item nicht -> Dauer explizit
            // korrekt setzen (sonst 0/doppelt -> Song spielt in die Stille weiter).
            let dur = knownDuration(for: t)
            if let inItem = player.currentItem { applyDuration(for: inItem, serverDur: dur) }
            else { duration = dur }
            updateNowPlaying(title: t.name, artist: t.artist, album: t.album, dur: dur, art: t.image, live: false)
            Task { await api.postHistory(t, contextName: ctxName, contextURI: ctxURI) }
        }
        persistSnapshot()
        prefetchUpcoming()
    }

    private func detachTimeObserver(from p: AVPlayer) {
        if let t = timeObserver { p.removeTimeObserver(t); timeObserver = nil }
    }

    // MARK: - Equalizer
    /// Alles, was am Klang eines Songs hängt: Equalizer, Klangraum, Lautstärke. nil = unverändert.
    private func klangMix(for item: AVPlayerItem, uri: String?) async -> AVAudioMix? {
        let faktor: Float? = normalisieren && !isRadio ? uri.flatMap { PegelMerker.shared.faktor($0) } : nil
        return await makeEQAudioMix(for: item, preset: eqPreset, klangraum: klangraumAn, faktor: faktor)
    }
    private var klangNoetig: Bool { !eqPreset.isFlat || klangraumAn || (normalisieren && !isRadio) }

    private func applyEQ(to item: AVPlayerItem, thenResume: Bool = false) {
        if !klangNoetig {
            item.audioMix = nil
            if thenResume, wantPlay { resume() }     // Pause während des Ladens gilt
            return
        }
        // Mix VOR dem Start setzen, sonst spielt der Song kurz "dry" und der
        // EQ-Tap kickt erst mitten rein -> Ruckler/komischer Klang beim
        // Songwechsel (am deutlichsten bei Bass-Boost).
        let uri = current?.uri
        Task {
            let mix = await klangMix(for: item, uri: uri)
            await MainActor.run {
                item.audioMix = mix
                // Der Mix braucht einen Moment. Inzwischen gescheitert, angehalten oder weitergeschaltet:
                // nicht wieder anwerfen, sonst lädt der Player ewig (toter Song) oder spielt trotz Pause.
                if thenResume, wantPlay, player.currentItem === item, item.status != .failed { resume() }
            }
        }
    }
    private func applyEQToCurrent() {
        guard let item = player.currentItem else { return }
        let uri = current?.uri
        if !klangNoetig { item.audioMix = nil }
        else { Task { item.audioMix = await klangMix(for: item, uri: uri) } }
    }

    // MARK: - Klangraum
    /// Stärke aus der iPhone-Lautstärke: geschätzte Lautheit = −9 LUFS (typischer Song) + 40·log10(Lautstärke),
    /// ab −16 setzt er ein, bei −28 ist er voll (wie am PC). Laut gehört = 0 = unverändert.
    func klangraumStaerke() -> Double {
        guard klangraumAn else { return 0 }
        let v = max(0.01, Double(AVAudioSession.sharedInstance().outputVolume))
        let pegel = -9 + 40 * log10(v)
        return min(1, max(0, (-16 - pegel) / 12))
    }

    func klangraumNachregeln() {
        let st = klangraumStaerke()
        KlangraumZiel.shared.s = Float(st)
        // Lief der Song ohne Tap (Datei ohne Klangraum), jetzt nachrüsten. HLS kann keinen Tap, dort ab dem nächsten Song.
        if st > 0, let item = player.currentItem, item.audioMix == nil,
           !((item.asset as? AVURLAsset)?.url.path.hasSuffix(".m3u8") ?? false) { applyEQToCurrent() }
    }

    private func klangraumRouteLesen() {
        guard let o = AVAudioSession.sharedInstance().currentRoute.outputs.first else {
            klangraumRouteId = ""; klangraumAusgabe = ""; klangraumAn = false; klangraumNachregeln(); return
        }
        klangraumRouteId = o.portType.rawValue + ":" + o.uid
        klangraumAusgabe = o.portName
        klangraumAn = klangraumRouten[klangraumRouteId] ?? true
        klangraumNachregeln()
    }

    /// Schalter in den Einstellungen: gilt für das gerade verbundene Ausgabegerät.
    func klangraumSetzen(_ an: Bool) {
        guard !klangraumRouteId.isEmpty else { return }
        klangraumRouten[klangraumRouteId] = an
        UserDefaults.standard.set(klangraumRouten, forKey: "klangraumRouten")
        klangraumAn = an
        KlangraumZiel.shared.s = Float(klangraumStaerke())
        applyEQToCurrent()
    }
    /// Wird vom Time-Observer (~alle 0.5s waehrend der Wiedergabe) aufgerufen —
    /// laeuft so auch im Hintergrund, solange Audio spielt.
    private func checkSleep() {
        guard let dl = sleepDeadline else { return }
        let remaining = dl.timeIntervalSinceNow
        sleepRemaining = max(0, Int(ceil(remaining)))
        if remaining <= 0 {
            sleepDeadline = nil
            sleepRemaining = 0
            pause()
            player.volume = 1.0          // fuer die naechste Wiedergabe zuruecksetzen
        } else if remaining <= 6 {
            player.volume = Float(max(0, remaining / 6))   // sanfter Fade-out
        }
    }

    /// Auto-Advance-Fallback: manche (transkodierten) Navidrome-Streams feuern KEIN
    /// sauberes .AVPlayerItemDidPlayToEndTime. Wenn wir am BEKANNTEN Track-Ende stehen
    /// und die Position ~1.5s nicht mehr vorankommt, selbst weiterschalten. Schneidet
    /// nie zu frueh ab: setzt Stillstand am Ende voraus (laufende Songs ticken weiter).
    /// Haelt die angezeigte Dauer mit dem Player synchron. Manche FLAC-Header geben
    /// eine zu KURZE Laenge an -> die Linie war „fertig", der Ton lief noch weiter.
    /// Wir uebernehmen die echte Player-Dauer und ziehen, falls der Ton ueber die
    /// bekannte Dauer hinauslaeuft, die Linie nach (statt am Ende zu kleben).
    private func syncDuration() {
        guard !isRadio, !loading else { return }
        if live != nil {
            if abs(duration - liveDuration) > 0.75 { duration = liveDuration }
            return
        }
        let meta = knownDuration(for: current)
        if meta > 0 {
            if let item = player.currentItem {
                let raw = CMTimeGetSeconds(item.duration)
                if raw.isFinite, raw > meta * 1.5, let uri = current?.uri, !durationDiagLogged.contains(uri) {
                    durationDiagLogged.insert(uri)
                    diag("play_duration_double", "\(trackDiag(current)) raw=\(Int(raw)) shown=\(Int(duration))")
                }
            }
            if abs(duration - meta) > 0.75 { duration = meta }
            return
        }
        if let item = player.currentItem {
            let d = CMTimeGetSeconds(item.duration)
            // iOS-Doppel-Dauer-Bug: bei m4a mit eingebetteter Cover-Bild-Spur
            // (mjpeg) meldet AVFoundation die DOPPELTE item.duration. Wenn die
            // Metadaten-Laenge bekannt ist und der Player-Wert >1.5x davon liegt,
            // NICHT uebernehmen — sonst springt die Leiste alle 0.5s wieder auf
            // doppelt und Seeking landet im leeren Phantom-Bereich.
            let doubled = (meta > 0 && d.isFinite && d > meta * 1.5)
            if doubled, abs(duration - meta) > 0.75 { duration = meta }
            if d.isFinite, d > 0, !doubled, abs(d - duration) > 0.75 { duration = d }
        }
        // Nachziehen (FLAC-Header zu kurz) — aber NICHT wenn wir die Dauer
        // bewusst auf der kuerzeren Metadaten-Laenge halten (sonst wuerde
        // Phantom-Stille nach dem echten Ende die Leiste wieder verlaengern).
        let holdingMeta = (meta > 0 && duration > 0 && duration <= meta + 1.0)
        let mayStretchDuration = (source == "navidrome" || source == "offline")
        if mayStretchDuration, duration > 0, currentTime > duration + 0.3, !holdingMeta { duration = currentTime }
    }

    private func checkEndStall() {
        guard isPlaying, !loading, !isRadio, !crossfading, live == nil, duration > 1 else { endStallTicks = 0; return }
        let meta = knownDuration(for: current)
        if meta > 0, currentTime > meta + 1.0 {
            let raw = player.currentItem.map { CMTimeGetSeconds($0.duration) } ?? 0
            if raw.isFinite, raw > meta * 1.5 {
                diag("play_meta_end", "\(trackDiag(current)) pos=\(Int(currentTime)) meta=\(Int(meta)) raw=\(Int(raw))")
                next(auto: true); return
            }
        }
        // Phantom-Stille nach Doppel-Dauer-Bug: item.duration ist DOPPELT, wir halten
        // die Leiste auf der echten (Meta-)Dauer -> der Player spielt aber stumm in
        // die zweite Haelfte weiter (currentTime laeuft ueber die echte Dauer, EOF
        // kommt erst bei der doppelten). Der Stall-Fallback unten greift NICHT, weil
        // die Position weiterzaehlt. Sobald sie klar uebers echte Ende laeuft UND die
        // Roh-Dauer >1.5x der gehaltenen ist (= Doppel-Dauer bestaetigt), selbst
        // weiterschalten -> kein minutenlanges stummes Nachlaufen mehr.
        if let item = player.currentItem {
            let raw = CMTimeGetSeconds(item.duration)
            if raw.isFinite, raw > duration * 1.5, currentTime > duration + 1.5 {
                next(auto: true); return
            }
        }
        // Sonst: nur ganz am Ende (<=0.6s Rest) und nach laengerem Stillstand -> EOF
        // kriegt klar Vorrang, kein verfruehtes Abschneiden. Doppel-Advance faengt der
        // Debounce in next(auto:) ab, falls EOF doch noch kommt.
        guard currentTime >= duration - 0.6 else { endStallTicks = 0; return }
        if abs(currentTime - lastStallTime) < 0.05 { endStallTicks += 1 } else { endStallTicks = 0 }
        lastStallTime = currentTime
        if endStallTicks >= 6 {        // ~3s Stillstand am Ende -> EOF kam offenbar nicht
            endStallTicks = 0
            next(auto: true)
        }
    }

    /// Aktuellen Song an die Statistik melden. Wird beim Wechsel, beim Stoppen
    /// und beim Wegschalten in den Hintergrund gerufen. `statSent` verhindert
    /// Doppelmeldungen, wenn mehrere dieser Wege zusammenfallen.
    /// `partial: true` = Zwischenstand. Der Server zaehlt ihn NICHT als
    /// Wiedergabe und schreibt ihn nicht ins Hoerprotokoll — er nutzt ihn nur,
    /// um einen Song ggf. schon mittendrin lokal abzulegen. Wichtig fuer den
    /// Hintergrund: die App spielt dort WEITER, der Song ist also nicht vorbei.
    /// Wuerde man das als echte Meldung schicken, waere die spaetere Meldung am
    /// Songende blockiert und der Song galte faelschlich als abgebrochen.
    func flushPlayStats(completed: Bool, partial: Bool = false) {
        guard !statVid.isEmpty, let t = statTrack else { return }
        if !partial && statSent { return }
        let listened = Int(currentTime.isFinite ? max(0, currentTime) : 0)
        // Unter 3 s zählt nicht als gehört; weitergedrückt steht es im eigenen Protokoll (22.12.2026, wie Web)
        let kurz = !partial && !completed && listened <= 2 && spurGrund == "weiter"
        guard listened > 2 || kurz else { return }
        let dur = Int(duration.isFinite && duration > 0 ? duration : metaDur)
        let done = completed || (dur > 0 && listened >= dur - 3)
        var spur: [String: Any]?
        if !partial, var sp = statSpur {
            // Grund fürs Ende: lief durch (ende), weiter/zurück gedrückt, App beendet (zu), anderer Song gewählt (wahl)
            let g = spurGrund
            let grund = (g == "auto" || (g.isEmpty && done)) ? "ende" : (g.isEmpty ? "wahl" : g)
            sp.ev.append(["e", spurRel, Self.r1(currentTime), done ? "ende" : "abbruch", grund])
            spur = ["start": Int(sp.start.timeIntervalSince1970 * 1000), "ev": sp.ev, "gehoert": Self.r1(sp.gehoert)]
            statSpur = nil
        }
        if !partial { statSent = true }
        let vid = statVid, cn = statCtxName, cu = statCtxURI, src = statSource, plan = statPlan
        let laut = statLaut, ausgabe = statAusgabe
        Task { await api.postPlayStats(videoId: vid, track: t, listened: listened,
                                       duration: dur, completed: done,
                                       contextName: cn, contextURI: cu, source: src,
                                       partial: partial, spur: spur, plan: plan,
                                       laut: laut, ausgabe: ausgabe, kurz: kurz) }
    }

    private var lastAutoAdvance = Date.distantPast   // Doppel-Advance-Schutz (EOF + Stall-Fallback)
    func next(auto: Bool = false, fehler: Bool = false, direkt: Bool = false) {
        if !auto, !fehler, !direkt, setLive, manualQueue.isEmpty { setWeiter(); return }
        qualNaechsterAuto = auto || fehler
        // Einfach hören: in den ersten 30 s weggedrückt → Rest gleich neu planen (18.12.2026, wie Web);
        // „Für dich“ auch bei neuen Songs und spät im Song (22.12.2026); der Server deutet es nach den Sekunden
        let wegSek = currentTime
        let fastZuEnde = duration > 0 && wegSek >= 0.85 * duration
        let fruehWeg: String? = (!auto && !fehler && laufSitzung != nil
                                 && ((laufModus == nil && !laufNeu && wegSek < 30)
                                     || (laufModus == "fuerdich" && (wegSek < 30 || !fastZuEnde)))) ? current?.uri : nil
        spurMerk(auto || fehler ? "auto" : "weiter")
        flushPlayStats(completed: auto)   // auto = Song lief bis zum Ende
        if crossfading { completeCrossfade(); return }
        if auto {
            // EOF und der Stall-Fallback koennen fast gleichzeitig next() rufen ->
            // Doppel-Advance (springt 1 Song zu weit ODER trifft das Queue-Ende und
            // pausiert faelschlich -> Stille). Innerhalb 1.2s nur EINEN Advance zulassen.
            if Date().timeIntervalSince(lastAutoAdvance) < 1.2 { return }
            lastAutoAdvance = Date()
        }
        if auto && sleepAtEnd { sleepAtEnd = false; pause(); return }
        if isRadio { return }
        if auto && repeatMode == .one { seek(liveConcert ? liveStart : 0); resume(); return }
        // 1) Manuelle Queue (Play-Next/Add-to-Queue) zuerst
        if !manualQueue.isEmpty {
            let inj = manualQueue.removeFirst()
            let at = min(index + 1, queue.count)
            queue.insert(inj, at: at)
            index = at
            loadCurrent(autoplay: true)
            return
        }
        guard !queue.isEmpty else { return }
        // 2) Ende der Queue
        if index >= queue.count - 1, autoplaySeed != nil || laufSitzung != nil, let fill = startAutoplayFill() {
            // Weiter gedrueckt, bevor der Nachschub da ist: kurz warten, statt
            // die bisherigen Songs neu zu mischen.
            guard !autoplayWaiting else { return }
            autoplayWaiting = true
            let gen = autoplayGen
            Task {
                await fill.value
                guard gen == autoplayGen else { return }
                autoplayWaiting = false
                next()
            }
            return
        }
        if index >= queue.count - 1 {
            if shuffle && queue.count > 1 {        // neu mischen, von vorne (wie PWA)
                queue = fisherYates(queue, anchor: nil); index = 0
                loadCurrent(autoplay: true); return
            }
            if repeatMode == .all {                // auf Anfang
                index = 0; loadCurrent(autoplay: true); return
            }
            pause(); return                        // repeat off, kein Shuffle -> stop
        }
        // 3) Normaler sequenzieller Advance
        index += 1
        loadCurrent(autoplay: true)
        if let u = fruehWeg, !u.isEmpty { laufSprung(u, sek: Int(wegSek)) }
    }
    /// Server plant den Rest ohne den weggedrückten Song neu; nach 2 Sprüngen in Folge raus aus dieser Ecke.
    private func laufSprung(_ uri: String, sek: Int) {
        guard let s = laufSitzung else { return }
        let gen = autoplayGen
        Task {
            let r = await api.lauf("next", ["sitzung": s, "ersetzen": true, "uebersprungen": uri, "sek": sek,
                                            "aktuell": current?.uri ?? ""], modus: laufModus)
            guard gen == autoplayGen, let a = r.antwort, a.ok, !(a.tracks ?? []).isEmpty else { return }
            laufAnhaengen(a.tracks ?? [], gruende: r.gruende, plaene: r.plaene, ersetzen: true)
        }
    }
    func prev() {
        spurMerk("zurueck")
        flushPlayStats(completed: false)
        if isRadio { return }
        let songStart = liveConcert ? liveStart : 0
        if currentTime - songStart > 10 || queue.isEmpty { seek(songStart); return }   // >10s -> Anfang (wie PWA)
        var target = (index - 1 + queue.count) % queue.count
        // Zurueck aus einem fremden Song in ein Konzert: wieder bei 0:00 anfangen.
        if let vid = queue[target].liveRange?.vid, queue[index].liveRange?.vid != vid {
            while target > 0, queue[target - 1].liveRange?.vid == vid { target -= 1 }
        }
        index = target
        loadCurrent(autoplay: true)
    }
    func playAt(_ i: Int) {
        guard queue.indices.contains(i) else { return }
        index = i; loadCurrent(autoplay: true)
    }
    /// Läuft der Song von YouTube (gestreamt oder vorgepuffert) und kommt er von Spotify?
    /// Dann gibt es „Andere Fassung“ im Player.
    var fassungMoeglich: Bool {
        guard !isRadio, let t = current, t.uri.hasPrefix("spotify:track:"), t.liveRange == nil else { return false }
        return source == "youtube" || (source == "buffer" && !videoId.isEmpty)
    }

    /// „Falsche Fassung“ (AUFTRAG 4.2): laufendes Video auf die Negativliste, sofort die
    /// nächstbeste Fassung desselben Songs spielen. Läuft der Song nicht, gilt die Wahl fürs nächste Mal.
    func falscheFassung(_ t: Track) async -> (ok: Bool, meldung: String, keinAnderer: Bool) {
        let laeuft = current?.uri == t.uri
        let r = await api.ytFalscheFassung(t, currentVideoId: laeuft ? videoId : "")
        guard r.ok else { return (false, r.fehler ?? "Keine andere Fassung gefunden", r.keinAnderer) }
        if laeuft { reloadCurrent() }
        return (true, (laeuft ? "Spielt jetzt: " : "Nächstes Mal: ") + (r.titel.isEmpty ? "andere Fassung" : r.titel), false)
    }

    /// Aktuellen Track neu laden (z.B. nach YT-Match-Override) — Prebuffer/Fail-Cache
    /// fuer diesen Track verwerfen, damit die neue Version frisch gestreamt wird.
    func reloadCurrent() {
        guard !isRadio, let uri = current?.uri else { return }
        if let url = prebuf[uri] { try? FileManager.default.removeItem(at: url); prebuf[uri] = nil }
        failedOffline.remove(uri)
        loadCurrent(autoplay: true)
    }
    /// Tap auf einen Eintrag in "Als Nächstes" (manuelle Queue + Rest).
    func playUpNext(_ offset: Int) {
        if offset < manualQueue.count {
            let t = manualQueue.remove(at: offset)
            let at = min(index + 1, queue.count)
            queue.insert(t, at: at); index = at
            loadCurrent(autoplay: true)
        } else {
            let real = index + 1 + (offset - manualQueue.count)
            if queue.indices.contains(real) { index = real; loadCurrent(autoplay: true) }
        }
    }
    /// Podcast-Hoerstand ~alle 5s lokal sichern (der Zeit-Observer feuert 2x/Sek.).
    private func savePodcastProgress() {
        guard isEpisode, let uri = current?.uri, !uri.isEmpty else { return }
        guard Date().timeIntervalSince(lastPodSave) > 5 else { return }
        lastPodSave = Date()
        PodcastProgress.set(uri, pos: currentTime, dur: duration)
    }

    func seek(_ t: Double) {
        var target = max(0, t)
        if duration > 0 { target = min(target, duration) }
        if statSpur != nil, abs(target - currentTime) >= 1 {
            spurEv(["v", spurRel, Self.r1(currentTime), Self.r1(target)])
            statSpur?.pos = target
        }
        seekFile(target + liveOffset)
    }
    /// Position in der Audiodatei (bei einem einzelnen Konzert-Song != Anzeige).
    private func seekFile(_ target: Double) {
        if crossfading { abortCrossfade() }
        liveSeeks += 1
        let cm = CMTime(seconds: target, preferredTimescale: 1000)
        player.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            Task { @MainActor in
                guard let self else { return }
                self.liveSeeks -= 1
                if self.setStumm, self.liveSeeks == 0 { self.setStumm = false; self.player.volume = 1 }
                let actual = CMTimeGetSeconds(self.player.currentTime())
                let pos = actual.isFinite ? actual : target
                self.currentTime = max(0, pos - self.liveOffset)
                self.syncLiveToPosition(pos)
                self.updateElapsed()
                self.diag("play_seek", "\(self.trackDiag(self.current)) target=\(Int(target)) actual=\(Int(self.currentTime)) finished=\(finished)")
            }
        }
    }
    func toggleShuffle() {
        let wasOff = !shuffle
        shuffle.toggle()
        saveMode()
        spurAktion(shuffle ? "shuffle_on" : "shuffle_off")
        // Spotify graut Shuffle in diesem Modus aus: die Folge bleibt, wie sie ist.
        guard queue.count > 1, autoplaySeed == nil, laufSitzung == nil else { return }
        let cur = current
        if wasOff {
            if original.isEmpty || original.count != queue.count { original = queue }  // pre-Shuffle-Reihenfolge sichern
            queue = fisherYates(queue, anchor: cur)   // ON: laufenden Track als Anker, Rest mischen
            index = 0
        } else {
            // OFF: Original-Reihenfolge wieder her, ab Position des laufenden Songs
            let src = original.isEmpty ? queue : original
            if let c = cur, let pos = src.firstIndex(where: { $0.uri == c.uri }) {
                queue = src; index = pos
            } else if let c = cur {
                queue = [c] + src.filter { $0.uri != c.uri }; index = 0
            } else {
                queue = src; index = 0
            }
        }
    }
    func cycleRepeat() { setRepeat(repeatMode == .off ? .all : (repeatMode == .all ? .one : .off)) }
    func setRepeat(_ m: RepeatMode) {
        repeatMode = m; saveMode()
        spurAktion(m == .off ? "wiederholen_off" : (m == .all ? "wiederholen_all" : "wiederholen_one"))
    }

    /// Relativ vor/zurueck springen (Podcast ±10s).
    func skip(_ delta: Double) {
        var t = currentTime + delta
        if t < 0 { t = 0 }
        if duration > 0 { t = min(t, duration) }
        seek(t)
    }

    /// "Als Nächstes spielen" -> vorne in die manuelle Queue (wird zuerst gespielt).
    func playNext(_ t: Track) {
        if !hasContent || isRadio { play(tracks: [t]); return }
        spurAktion("als_naechstes")
        manualQueue.insert(t, at: 0)
        warmupServer([t], current: current)
        prefetchUpcoming()
    }
    /// "Zur Warteschlange" -> ans Ende der manuellen Queue.
    func addToQueue(_ t: Track) {
        if !hasContent || isRadio { play(tracks: [t]); return }
        spurAktion("warteschlange")
        manualQueue.append(t)
        warmupServer(Array(upNext.prefix(max(1, prebufferCount))), current: current)
    }
    /// "Als Nächstes" (manuelle Queue + Rest der Playback-Queue) umsortieren.
    func moveUpNext(from source: IndexSet, to destination: Int) {
        var up = upNext
        guard !up.isEmpty else { return }
        up.move(fromOffsets: source, toOffset: destination)
        manualQueue = up                                       // alles Kommende wird manuelle Queue
        if index + 1 < queue.count { queue.removeSubrange((index + 1)...) }
    }
    /// Einen kommenden Track entfernen (Offset relativ zu upNext).
    func removeUpNext(at offset: Int) {
        if offset < manualQueue.count { manualQueue.remove(at: offset) }
        else {
            let real = index + 1 + (offset - manualQueue.count)
            if queue.indices.contains(real) { queue.remove(at: real) }
        }
    }
    /// Alle kommenden Tracks leeren (aktueller bleibt).
    func clearUpNext() {
        manualQueue = []
        if !isRadio, index + 1 < queue.count { queue.removeSubrange((index + 1)...) }
    }

    private func loadCurrent(autoplay: Bool) {
        guard let track = current else { return }
        // Bisherigen Song melden, bevor ein ANDERER startet (Tippen auf einen Song, Springen in
        // der Warteschlange, Senden an …). next()/prev() melden schon vorher, dann ist statSent gesetzt.
        if let prev = statTrack, !statSent, prev.uri != track.uri { flushPlayStats(completed: false) }
        if crossfading { abortCrossfade() }
        if let r = bereich(track), live?.vid == r.vid, player.currentItem != nil, !primedNotLoaded {
            jumpInConcert(r, autoplay: autoplay)
            return
        }
        clearLive()
        if autoplay { qualStart(track) } else { qualEnde() }
        primedNotLoaded = false
        endStallTicks = 0; lastStallTime = -1.0      // Stall-Erkennung fuer neuen Track zuruecksetzen
        durationDiagLogged.remove(track.uri)
        if autoplay { wantPlay = true }
        persistSnapshot()
        updateRemoteForContent()
        loading = true; currentTime = 0; duration = track.durationSec; source = ""; streamCache = ""; metaDur = knownDuration(for: track)
        videoId = ""; ytSicher = true
        // Podcast: gespeicherten Hoerstand vormerken -> Seek passiert, sobald der
        // Player bereit ist (siehe readyToPlay-Observer).
        pendingSeek = track.uri.hasPrefix("spotify:episode:") ? PodcastProgress.get(track.uri) : handoffPosition
        handoffPosition = 0
        diag("play_load_start", "\(trackDiag(track)) prebuf=\(prebuf[track.uri] != nil) busy=\(prebufBusy.contains(track.uri))")
        player.volume = 1                                   // aktiver Track immer voll (Einblenden nur in der Ueberblende)
        AudioSessionManager.activate()                       // Kategorie+aktiv (mit Retry) -> auch nach Stunden Idle kein stummer Song
        updateNowPlaying(title: track.name, artist: track.artist, album: track.album,
                         dur: metaDur, art: track.image, live: false)
        cancelPrebuffers()
        // Offline vorhanden (und diese Session nicht als fehlerhaft markiert)? -> lokal abspielen
        if track.liveRange == nil, let local = downloads?.localURL(for: track.uri), !failedOffline.contains(track.uri) {
            source = "offline"
            statBegin(track, key: "-")
            let item = makeItem(local)
            attachItemObservers(item)
            player.replaceCurrentItem(with: item)
            applyEQ(to: item, thenResume: autoplay)
            loading = false
            backfillDurationIfNeeded(for: track)
            pegelNachfragen(track)
            Task { await api.postHistory(track, contextName: ctxName, contextURI: ctxURI) }
            prefetchUpcoming()
            return
        }
        // Vorgepuffert (Offline-Buffer)? -> lokale Temp-Datei sofort spielen.
        if let pre = prebuf[track.uri], FileManager.default.fileExists(atPath: pre.path) {
            source = "buffer"
            let k = prebufKeyFor[track.uri] ?? ""
            videoId = (k.count == 11 && !k.hasPrefix("navi-")) ? k : ""
            statBegin(track, key: prebufKeyFor[track.uri] ?? "-")
            let item = makeItem(pre)
            attachItemObservers(item)
            player.replaceCurrentItem(with: item)
            applyEQ(to: item, thenResume: autoplay)
            loading = false
            backfillDurationIfNeeded(for: track)
            pegelNachfragen(track)
            Task { await api.postHistory(track, contextName: ctxName, contextURI: ctxURI) }
            prefetchUpcoming()
            return
        }
        // Alten Track SOFORT stoppen, bevor wir (async) die Stream-URL holen.
        // Sonst laeuft der vorherige Song weiter, waehrend Player-UI + Lockscreen
        // schon die Metadaten des neuen (ggf. fehlschlagenden) Tracks zeigen ->
        // "falsche Metadaten, aber alter Song spielt". Kurze Stille beim Laden ist ok.
        player.replaceCurrentItem(with: nil)
        let myIndex = index
        Task(priority: .userInitiated) {
            do {
                let started = Date()
                let r = try await api.streamURL(for: track)
                // Zum ersten Mal gehört: Lautheit holen, bevor der erste Ton kommt. Der Server holt dabei auch die Adresse.
                if r.ok, normalisieren, r.source == "youtube", !PegelMerker.shared.kennt(track.uri) {
                    await api.pegelHolen(uri: track.uri, videoId: r.videoId ?? "")
                }
                guard myIndex == index, !isRadio else { return }
                guard r.ok, let rel = r.url, let url = api.absoluteURL(rel) else {
                    loading = false
                    diag("play_stream_fail", "\(trackDiag(track)) ok=\(r.ok) err=\(r.error ?? "")")
                    qualFehler("keine Quelle" + ((r.error ?? "").isEmpty ? "" : ": " + String((r.error ?? "").prefix(100))))
                    skipAfterStreamFailure()
                    return
                }
                source = r.source ?? ""
                streamCache = r.stream_cache ?? ""
                videoId = r.source == "youtube" ? (r.videoId ?? "") : ""
                ytSicher = r.sicher ?? true
                statBegin(track, key: Self.statKey(videoId: r.videoId, navidromeId: r.navidromeId))
                metaDur = Double(r.duration ?? 0)
                if metaDur > 0 { streamDurations[track.uri] = metaDur }
                applyLive(r.live, tracks: r.live_tracks)
                let ms = Int(Date().timeIntervalSince(started) * 1000)
                diag("play_stream_ok", "\(trackDiag(track)) ms=\(ms) respDur=\(r.duration ?? 0) video=\(r.videoId ?? "") cache=\(streamCache) pegel=\(r.gain ?? 0)")
                UserDefaults.standard.set(source, forKey: "lastSource_\(profileScope)")
                let played = track
                Task { await api.postHistory(played, contextName: ctxName, contextURI: ctxURI) }
                // Die rohe YouTube-Datei tastet AVPlayer sekundenlang ab, HLS startet sofort.
                // Der EQ-Tap laeuft nur auf der Datei.
                var first = url
                hlsFallback = nil
                // Klangraum und Anheben brauchen den Tap, also die Datei: HLS nur, wenn beide gerade nichts täten
                // (unter 1,5 dB Unterschied lohnt der langsamere Start nicht)
                let anheben = normalisieren && (PegelMerker.shared.faktor(track.uri) ?? 1) > 1.19
                if let h = r.hls, eqPreset.isFlat, !anheben, klangraumStaerke() < 0.05, let hu = api.absoluteURL(h) {
                    first = hu
                    hlsFallback = (track.uri, url)
                }
                let item = makeItem(first)
                // Zum Start reicht ein Abschnitt, nach readyToPlay gilt wieder die normale Pufferung.
                if hlsFallback != nil { item.preferredForwardBufferDuration = 12 }
                attachItemObservers(item)
                player.replaceCurrentItem(with: item)
                applyEQ(to: item, thenResume: autoplay)
                if hlsFallback != nil { watchHLS(item) }
                loading = false
                streamFailStreak = 0
                prefetchUpcoming()
            } catch {
                guard myIndex == index, !isRadio else { return }
                loading = false
                diag("play_stream_error", "\(trackDiag(track)) err=\(error.localizedDescription)")
                qualFehler("Netzfehler: " + String(error.localizedDescription.prefix(100)))
                skipAfterStreamFailure()
            }
        }
    }

    /// Kommt HLS nicht in Gang, uebernimmt die Direktdatei.
    private func watchHLS(_ item: AVPlayerItem) {
        hlsWatchdog?.cancel()
        hlsWatchdog = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard let self, !Task.isCancelled, self.player.currentItem === item,
                  item.status != .readyToPlay else { return }
            self.diag("play_hls_slow", self.trackDiag(self.current))
            self.fallBackFromHLS()
        }
    }

    @discardableResult
    private func fallBackFromHLS() -> Bool {
        guard let f = hlsFallback, f.uri == current?.uri else { return false }
        hlsFallback = nil
        hlsWatchdog?.cancel()
        pendingSeek = currentTime
        let item = makeItem(f.url)
        attachItemObservers(item)
        player.replaceCurrentItem(with: item)
        applyEQ(to: item, thenResume: wantPlay)
        return true
    }

    /// Robustheits-Netz: ein einzelner Song ohne Stream-URL darf die Wiedergabe
    /// nicht einfrieren -> kurz warten (Server-Schluckauf abfedern), dann zum
    /// naechsten Song. Der Streak-Cap stoppt nach zu vielen Fehlern in Folge
    /// (z.B. Server komplett down) mit Pause statt einer Endlos-Skip-Schleife.
    private func skipAfterStreamFailure() {
        guard wantPlay, !isRadio, queue.count > 1 else {
            // Kein naechster Song: ehrlich anhalten, sonst zeigt der Knopf Pause, obwohl nichts spielt.
            if !isRadio { loading = false; pause() }
            return
        }
        if source == "youtube" {
            loading = false
            pause()
            return
        }
        streamFailStreak += 1
        diag("play_skip_after_fail", "\(trackDiag(current)) streak=\(streamFailStreak)")
        if streamFailStreak >= min(queue.count, 8) {
            streamFailStreak = 0
            pause()
            return
        }
        let failedIdx = index
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard let self, self.wantPlay, !self.isRadio,
                  self.index == failedIdx, !self.isPlaying, !self.loading else { return }
            self.next(fehler: true)
        }
    }

    // MARK: - Radio
    func playRadio(_ s: RadioStation, isRetry: Bool = false) {
        guard let url = URL(string: s.url) else { return }
        radioStation = s
        if !isRetry { radioRetries = 0 }
        if crossfading { abortCrossfade() }
        isRadio = true; primedNotLoaded = false   // sonst leitet resume() faelschlich in loadCurrent um
        stopAutoplay()
        queue = []; index = 0; manualQueue = []; original = []
        radioTitle = s.name; radioFavicon = s.favicon; radioNowPlaying = ""
        currentTime = 0; duration = 0; loading = true
        player.volume = 1                                   // Radio: volle Lautstaerke, kein Fade
        let item = makeItem(url)
        attachItemObservers(item)
        // ICY-StreamTitle (laufender Song) live mitlesen
        let mdOut = AVPlayerItemMetadataOutput(identifiers: nil)
        metaReader.onTitle = { [weak self] title in
            Task { @MainActor in
                guard let self, self.isRadio else { return }
                self.radioNowPlaying = title
                self.updateNowPlaying(title: self.radioTitle, artist: title.isEmpty ? "Live-Radio" : title,
                                      album: nil, dur: 0, art: self.radioFavicon, live: true)
            }
        }
        mdOut.setDelegate(metaReader, queue: .main)
        item.add(mdOut)
        player.replaceCurrentItem(with: item)
        updateNowPlaying(title: s.name, artist: "Live-Radio", album: nil, dur: 0, art: s.favicon, live: true)
        resume(); loading = false
    }

    /// Stream abgerissen: bis zu 5x mit wachsendem Abstand neu verbinden, dann anhalten.
    private func reconnectRadio() {
        guard isRadio else { return }
        guard wantPlay, let s = radioStation, radioRetries < 5 else {
            loading = false
            pause()
            return
        }
        radioRetries += 1
        let wait = UInt64(radioRetries) * 2_000_000_000
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: wait)
            guard let self, self.isRadio, self.wantPlay, self.radioStation == s else { return }
            self.playRadio(s, isRetry: true)
        }
    }

    // MARK: - Beobachter
    private func attachItemObservers(_ item: AVPlayerItem) {
        statusObs?.invalidate()
        statusObs = item.observe(\.status, options: [.new]) { [weak self] it, _ in
            guard let self else { return }
            Task { @MainActor in
                guard self.player.currentItem === it else { return }
                self.updateBuffering()
                if it.status == .readyToPlay {
                    self.hlsWatchdog?.cancel()
                    it.preferredForwardBufferDuration = 0
                    self.radioRetries = 0
                    let raw = CMTimeGetSeconds(it.duration)
                    self.diag("play_ready", "\(self.trackDiag(self.current)) raw=\(raw.isFinite ? Int(raw) : -1) serverDur=\(Int(self.metaDur))")
                    self.applyDuration(for: it, serverDur: self.metaDur)
                    if let t = self.current { self.streamRetried.remove(t.uri) }
                    // Podcast an der gemerkten Stelle fortsetzen
                    if self.live != nil, self.pendingSeek > 0 {
                        let target = self.pendingSeek
                        self.pendingSeek = 0
                        self.seekFile(target)
                    } else if self.pendingSeek > 1 {
                        let target = self.pendingSeek
                        self.pendingSeek = 0
                        self.player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                                         toleranceBefore: .zero, toleranceAfter: .zero)
                        self.currentTime = target
                        self.updateElapsed()
                        self.diag("podcast_resume", "\(self.trackDiag(self.current)) pos=\(Int(target))")
                    }
                    // Wiedergabe durchsetzen, falls play() vor readyToPlay kam (sonst 2x play noetig)
                    if self.wantPlay {
                        self.startOutput()
                        self.isPlaying = true; self.updateRate()
                    }
                } else if it.status == .failed {
                    if !self.isRadio {
                        let grund = "Audiofehler (\(self.source)): " + String((it.error?.localizedDescription ?? "?").prefix(100))
                        self.qualFehler(grund)
                        self.qualPush(["art": "fehler", "uri": self.current?.uri ?? "", "name": self.current?.name ?? "",
                                       "artist": self.current?.artist ?? "", "grund": grund, "quelle": self.source])
                    }
                    if self.isRadio {
                        self.reconnectRadio()
                    } else if self.fallBackFromHLS() {
                        self.diag("play_hls_failed", self.trackDiag(self.current))
                    } else if self.source == "offline", let t = self.current {
                        // Offline-Datei spielt gerade nicht -> NUR diese Session streamen.
                        // Datei NICHT loeschen (bleibt in der Offline-Bibliothek).
                        self.failedOffline.insert(t.uri)
                        self.source = ""
                        self.loadCurrent(autoplay: true)
                    } else if self.source == "buffer", let t = self.current {
                        // Vorgepufferte Datei unspielbar (z.B. falsch erkannte Endung) -> verwerfen
                        // und frisch streamen. Streaming nutzt den Content-Type -> kein Format-Raten.
                        if let u = self.prebuf[t.uri] { try? FileManager.default.removeItem(at: u) }
                        self.prebuf[t.uri] = nil
                        self.source = ""
                        self.loadCurrent(autoplay: true)
                    } else if let t = self.current, !self.streamRetried.contains(t.uri) {
                        // Gestreamter Track (z.B. abgelaufene YouTube-URL) -> einmal frische URL holen
                        self.streamRetried.insert(t.uri)
                        self.loadCurrent(autoplay: self.wantPlay)
                    } else {
                        // Auch der frische Versuch schlug fehl (toter YT-Match,
                        // unspielbares Format) -> nicht einfrieren, sondern zum
                        // naechsten Song. Vorher war hier ein No-Op = Player haengt.
                        self.loading = false
                        self.skipAfterStreamFailure()
                    }
                }
            }
        }
        if let e = endObs { NotificationCenter.default.removeObserver(e) }
        endObs = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self, weak item] _ in
            Task { @MainActor in
                guard let self, let item, self.player.currentItem === item else { return }
                if self.isRadio {
                    self.reconnectRadio()
                    return
                }
                self.next(auto: true)
            }
        }
    }
    private func addTimeObserver() {
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] t in
            guard let self else { return }
            Task { @MainActor in
                let c = CMTimeGetSeconds(t)
                if c.isFinite {
                    self.currentTime = max(0, c - self.liveOffset)
                    self.updateElapsed()
                    self.checkLiveWindow(c)
                }
                AkkuMess.shared.ton += 0.5
                self.savePodcastProgress()
                self.spurTick()
                self.syncDuration()
                self.applyFade()
                self.checkSleep()
                self.checkEndStall()
            }
        }
    }

    // MARK: - Lock-Screen
    /// Setzt self.duration korrekt inkl. iOS-Doppel-Dauer-Schutz. Wird vom readyToPlay-
    /// Observer UND vom Crossfade-Swap genutzt (dort feuert der status-Observer NICHT,
    /// weil das eingehende Item schon `readyToPlay` ist). Reihenfolge: Track-Metadaten /
    /// Server-Dauer; sonst echte Audiospur-Dauer (gegen das verdoppelte Gesamt-Asset bei
    /// m4a mit Cover-/Video-Spur). Datei selbst ist korrekt, nur Apples Decoder verzaehlt sich.
    private func applyDuration(for item: AVPlayerItem, serverDur: Double) {
        if live != nil { duration = liveDuration; return }
        let meta = max(knownDuration(for: current), serverDur)
        if meta > 0 {
            self.duration = meta
            return
        }
        let d = CMTimeGetSeconds(item.duration)
        guard d.isFinite, d > 0 else { return }
        self.duration = d
        Task { @MainActor in
            if let at = try? await item.asset.loadTracks(withMediaType: .audio).first,
               let tr = try? await at.load(.timeRange) {
                let ad = CMTimeGetSeconds(tr.duration)
                if ad.isFinite, ad > 0, d > ad * 1.5 { self.duration = ad }
            }
        }
    }

    private func updateNowPlaying(title: String, artist: String, album: String?, dur: Double, art: String?, live: Bool) {
        var info: [String: Any] = [MPMediaItemPropertyTitle: title, MPMediaItemPropertyArtist: artist]
        if let al = album { info[MPMediaItemPropertyAlbumTitle] = al }
        if dur > 0 { info[MPMediaItemPropertyPlaybackDuration] = dur }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = 0.0
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? playbackRate : 0.0
        info[MPNowPlayingInfoPropertyIsLiveStream] = live
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        npStand.pos = -1
        // Ohne expliziten playbackState bleibt der Zustand auf .unknown -> iOS
        // wertet die App als "spielt nicht mehr" und raeumt die Now-Playing-Kachel
        // (Lock-Screen/Control-Center) beim Pausieren viel zu frueh weg.
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
        // Relative Server-Bild-URLs aufloesen (sonst kein Cover am Lock-Screen)
        if let a = art, !a.isEmpty,
           let u = URL(string: a.hasPrefix("http") ? a : ImageBase.url + (a.hasPrefix("/") ? a : "/" + a)) {
            URLSession.shared.dataTask(with: u) { d, _, _ in
                guard let d, let image = UIImage(data: d) else { return }
                let art = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                DispatchQueue.main.async {
                    var i = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
                    i[MPMediaItemPropertyArtwork] = art
                    MPNowPlayingInfoCenter.default().nowPlayingInfo = i
                    Task { @MainActor [weak self] in self?.npStand.pos = -1 }   // Stelle beim nächsten Tick nachreichen
                }
            }.resume()
        }
    }
    /// Was der Sperrbildschirm zuletzt bekam. Er zählt selbst weiter, darum nur melden, wenn es nicht mehr stimmt.
    /// Bis 1.1.70 ging der ganze Eintrag samt Cover zweimal je Sekunde an iOS, auch bei gesperrtem Handy.
    private var npStand = (pos: -1.0, zeit: Date.distantPast, rate: 0.0, dauer: 0.0)
    private func updateElapsed() {
        let rate = isPlaying ? playbackRate : 0.0
        let soll = npStand.pos + Date().timeIntervalSince(npStand.zeit) * npStand.rate
        if npStand.pos >= 0, npStand.rate == rate, npStand.dauer == duration, abs(currentTime - soll) < 1 { return }
        npStand = (currentTime, Date(), rate, duration)
        var i = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        i[MPNowPlayingInfoPropertyElapsedPlaybackTime] = currentTime
        if duration > 0 { i[MPMediaItemPropertyPlaybackDuration] = duration }
        i[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? playbackRate : 0.0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = i
    }
    private func updateRate() {
        var i = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        i[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? playbackRate : 0.0
        if npStand.pos >= 0 {      // Stelle dieses Songs ist schon gemeldet: mitschicken, sonst zählt iOS ab der alten weiter
            i[MPNowPlayingInfoPropertyElapsedPlaybackTime] = currentTime
            npStand = (currentTime, Date(), isPlaying ? playbackRate : 0.0, npStand.dauer)
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = i
        // Zustand mitfuehren -> Kachel bleibt bei Pause erhalten (siehe updateNowPlaying).
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
    }
    private func setupRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in Task { @MainActor in self?.resume() }; return .success }
        c.pauseCommand.addTarget { [weak self] _ in Task { @MainActor in self?.pause() }; return .success }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in Task { @MainActor in self?.toggle() }; return .success }
        c.nextTrackCommand.addTarget { [weak self] _ in Task { @MainActor in self?.next() }; return .success }
        c.previousTrackCommand.addTarget { [weak self] _ in Task { @MainActor in self?.prev() }; return .success }
        c.changePlaybackPositionCommand.addTarget { [weak self] e in
            guard let e = e as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.seek(e.positionTime) }; return .success
        }
        // Podcast: 10s vor/zurueck im Lock-Screen
        c.skipForwardCommand.preferredIntervals = [NSNumber(value: 10)]
        c.skipBackwardCommand.preferredIntervals = [NSNumber(value: 10)]
        c.skipForwardCommand.addTarget { [weak self] _ in Task { @MainActor in self?.skip(10) }; return .success }
        c.skipBackwardCommand.addTarget { [weak self] _ in Task { @MainActor in self?.skip(-10) }; return .success }
    }

    /// Lock-Screen: Podcast -> 10s-Skip, Musik -> Track vor/zurueck.
    private func updateRemoteForContent() {
        let c = MPRemoteCommandCenter.shared()
        let ep = isEpisode
        c.nextTrackCommand.isEnabled = !ep
        c.previousTrackCommand.isEnabled = !ep
        c.skipForwardCommand.isEnabled = ep
        c.skipBackwardCommand.isEnabled = ep
    }
}
