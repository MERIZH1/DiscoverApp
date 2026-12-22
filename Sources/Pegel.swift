import AVFoundation

// Alle Songs gleich laut (22.12.2026), wie am PC (Server-Repo teile/pegel.py, Wiki `playback`, „Alle Songs gleich laut“).
// Der Server misst jeden Song und liefert mit der Stream-Adresse einen Faktor (0,25 bis 2, Ziel −11 LUFS).
// Er wirkt im EQ-Tap (EQ.swift). Angehobene Songs würden an den lautesten Stellen verzerren, darum läuft danach
// ein Begrenzer: Er schaut 96 Samples (2 ms) voraus und senkt kurz ab, bevor die Spitze kommt.

/// Fester Begrenzer für den Audio-Thread: kein Speicher anlegen, keine Sperren.
final class Begrenzer {
    private static let n = 96
    private let grenze: Float = 0.98
    private let l = UnsafeMutablePointer<Float>.allocate(capacity: Begrenzer.n)
    private let r = UnsafeMutablePointer<Float>.allocate(capacity: Begrenzer.n)
    private var pos = 0, halt = 0
    private var g: Float = 1, ziel: Float = 1, schritt: Float = 0
    private let zurueck: Float

    init(sampleRate: Double) {
        zurueck = Float(1 - exp(-1 / (0.12 * max(8000, sampleRate))))
        l.initialize(repeating: 0, count: Begrenzer.n)
        r.initialize(repeating: 0, count: Begrenzer.n)
    }
    deinit { l.deallocate(); r.deallocate() }

    /// Verarbeitet an Ort und Stelle; `b` und `a` dürfen derselbe Zeiger sein (Mono).
    func verarbeite(_ a: UnsafeMutablePointer<Float>, _ b: UnsafeMutablePointer<Float>, n: Int, faktor: Float) {
        let laenge = Begrenzer.n
        var pos = self.pos, halt = self.halt, g = self.g, ziel = self.ziel, schritt = self.schritt
        defer { self.pos = pos; self.halt = halt; self.g = g; self.ziel = ziel; self.schritt = schritt }
        for i in 0..<n {
            let x = a[i] * faktor, y = b[i] * faktor
            let spitze = max(abs(x), abs(y))
            let t = spitze <= grenze ? 1 : grenze / spitze
            if t < 1 { halt = laenge }
            if t < ziel {
                ziel = t
                schritt = max(schritt, (g - t) / Float(laenge))
            } else if halt > 0 { halt -= 1 } else { ziel = 1 }
            if g > ziel { g = max(ziel, g - schritt) } else { schritt = 0; g += (ziel - g) * zurueck }
            let ax = l[pos] * g, by = r[pos] * g
            l[pos] = x; r[pos] = y
            pos = pos + 1 == laenge ? 0 : pos + 1
            a[i] = ax; b[i] = by
        }
    }
}

/// Faktor je Song, gemerkt auf dem Gerät: Offline und vorgepufferte Songs fragen beim Start nicht erst den Server.
@MainActor
final class PegelMerker {
    static let shared = PegelMerker()
    /// Ungemessener Song: typisch −9 LUFS, Ziel −11.
    static let sonst: Float = 0.7943
    private var werte: [String: Double]
    private init() { werte = UserDefaults.standard.dictionary(forKey: "songPegel") as? [String: Double] ?? [:] }

    /// Nur Gemessenes merken; Ungemessenes wird beim nächsten Mal wieder gefragt.
    func merken(_ uri: String, _ r: StreamURLResponse) {
        guard !uri.isEmpty, let g = r.gain, g > 0, r.lufs != nil, werte[uri] != g else { return }
        if werte.count > 3000 { werte.removeAll() }
        werte[uri] = g
        UserDefaults.standard.set(werte, forKey: "songPegel")
    }
    func kennt(_ uri: String) -> Bool { werte[uri] != nil }
    func faktor(_ uri: String) -> Float { werte[uri].map { Float(min(2, max(0.25, $0))) } ?? Self.sonst }
}
