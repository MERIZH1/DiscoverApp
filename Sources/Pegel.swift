import AVFoundation

// Alle Songs gleich laut (22.12.2026, seit 23.12. nur noch lauter, nie leiser), wie am PC (Server-Repo teile/pegel.py,
// Wiki `playback`, „Alle Songs gleich laut“). Der Server liefert mit der Stream-Adresse einen Faktor (1 bis 2,5): Leise
// Songs kommen auf den typischen Song (−9 LUFS), laute bleiben unverändert und laufen ohne diesen Baustein.
// Der Faktor wirkt im EQ-Tap (EQ.swift). Spitzen, die dabei über den Anschlag kämen, würden kratzen. Darum läuft danach
// ein Begrenzer: Er schaut 5 ms voraus und nimmt die Lautstärke rund um die Spitze weich zurück.

/// Fester Begrenzer für den Audio-Thread: kein Speicher anlegen, keine Sperren.
/// Dieselbe Rechnung wie static/begrenzer-worklet.js im Server-Repo (dort geprüft: tools/begrenzer_test.js).
final class Begrenzer {
    private static let grenze: Float = 0.985
    private let n: Int
    private let k: Double
    private let l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>      // Verzögerung: n − 1 Samples
    private let e: UnsafeMutablePointer<Double>                                     // gleitendes Mittel der Hüllkurve
    private let qv: UnsafeMutablePointer<Double>, qi: UnsafeMutablePointer<Int>     // gleitendes Minimum (monotone Schlange)
    private var kopf = 0, len = 0, t = 0, pos = 0, ruhe = 0
    private var h = 1.0, summe: Double

    init(sampleRate: Double) {
        let sr = max(8000, sampleRate)
        n = max(16, Int((sr * 0.005).rounded()))
        k = 1 - exp(-1 / (sr * 0.06))
        summe = Double(n)
        l = .allocate(capacity: n); l.initialize(repeating: 0, count: n)
        r = .allocate(capacity: n); r.initialize(repeating: 0, count: n)
        e = .allocate(capacity: n); e.initialize(repeating: 1, count: n)
        qv = .allocate(capacity: n + 1); qv.initialize(repeating: 1, count: n + 1)
        qi = .allocate(capacity: n + 1); qi.initialize(repeating: 0, count: n + 1)
    }
    deinit { l.deallocate(); r.deallocate(); e.deallocate(); qv.deallocate(); qi.deallocate() }

    /// Verarbeitet an Ort und Stelle; `a` und `b` dürfen derselbe Zeiger sein (Mono).
    func verarbeite(_ a: UnsafeMutablePointer<Float>, _ b: UnsafeMutablePointer<Float>, n anzahl: Int, faktor: Float) {
        let n = self.n, m = n + 1
        var kopf = self.kopf, len = self.len, t = self.t, pos = self.pos, ruhe = self.ruhe, h = self.h, summe = self.summe
        defer { self.kopf = kopf; self.len = len; self.t = t; self.pos = pos; self.ruhe = ruhe; self.h = h; self.summe = summe }
        for i in 0..<anzahl {
            let x = a[i] * faktor, y = b[i] * faktor
            let spitze = max(abs(x), abs(y))
            let z: Double = spitze > Begrenzer.grenze ? Double(Begrenzer.grenze / spitze) : 1      // so viel müsste diese Stelle leiser
            // kleinstes z der letzten n Samples
            while len > 0, qv[(kopf + len - 1) % m] >= z { len -= 1 }
            let w = (kopf + len) % m
            qv[w] = z; qi[w] = t; len += 1
            if qi[kopf] <= t - n { kopf = (kopf + 1) % m; len -= 1 }
            let mi = qv[kopf]
            // sofort runter, langsam zurück, danach über n Samples gemittelt: keine Ecke, nie über der Grenze
            h = mi < h ? mi : h + (mi - h) * k
            if h > 0.99999 { h = 1 }
            summe += h - e[pos]; e[pos] = h
            if h == 1 { ruhe += 1; if ruhe >= n { summe = Double(n) } } else { ruhe = 0 }
            l[pos] = x; r[pos] = y
            let alt = pos + 1 == n ? 0 : pos + 1
            let g: Float = summe >= Double(n) ? 1 : Float(summe / Double(n))
            a[i] = l[alt] * g; b[i] = r[alt] * g
            pos = alt; t += 1
        }
    }
}

/// Faktor je Song, gemerkt auf dem Gerät: Offline und vorgepufferte Songs fragen beim Start nicht erst den Server.
@MainActor
final class PegelMerker {
    static let shared = PegelMerker()
    private var werte: [String: Double]
    private init() {
        UserDefaults.standard.removeObject(forKey: "songPegel")        // 1.1.77: Faktoren zum alten Ziel
        werte = UserDefaults.standard.dictionary(forKey: "songPegelLaut") as? [String: Double] ?? [:]
    }

    /// Nur Gemessenes merken; Ungemessenes wird beim nächsten Mal wieder gefragt.
    func merken(_ uri: String, _ r: StreamURLResponse) { merken(uri, gain: r.gain, lufs: r.lufs) }
    func merken(_ uri: String, gain: Double?, lufs: Double?) {
        guard !uri.isEmpty, let g = gain, g > 0, lufs != nil, werte[uri] != g else { return }
        if werte.count > 3000 { werte.removeAll() }
        werte[uri] = g
        UserDefaults.standard.set(werte, forKey: "songPegelLaut")
    }
    func kennt(_ uri: String) -> Bool { werte[uri] != nil }
    /// Faktor zum Anheben, nil = laut genug oder noch ungemessen: Der Song läuft unverändert.
    func faktor(_ uri: String) -> Float? { werte[uri].flatMap { $0 > 1.01 ? Float(min(2.5, $0)) : nil } }
}
