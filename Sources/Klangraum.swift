import AVFoundation

// Klangraum (20.12.2026): voller Klang auch bei leiser Lautstärke, wie am PC
// (Server-Repo static/klangraum-worklet.js, dort mit ffmpeg gegengeprüft, Wiki `playback`, „Klangraum“).
// Leise gehen zuerst Bass, Höhen, Breite und Hall unter. Je nach Stärke s (0..1):
//   Bass +6·s dB (Kuhschwanz 110 Hz), Höhen +3·s dB (8 kHz),
//   Mitte + 0,35·s × stark komprimierte Mitte (hebt leise Details, laute Stellen bleiben),
//   Seite × (1 + 0,41·s) + 0,8·s × stark komprimierte Seite (Breite und Hall), danach −1,6·s dB.
// s = 0 lässt das Signal unverändert. Läuft im EQ-Tap (EQ.swift), nur auf der Datei, nicht über HLS.

/// Zielstärke, vom PlayerController gesetzt (Lautstärke, Ausgabe), vom Audio-Thread gelesen.
final class KlangraumZiel: @unchecked Sendable {
    static let shared = KlangraumZiel()
    var s: Float = 0
}

private struct KrShelf {
    var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
    var z = [0.0, 0.0, 0.0, 0.0]          // je Kanal zwei Zustände

    // wie ffmpeg bass/treble: beta = sqrt(2A) statt RBJ 2·sqrt(A)
    mutating func setze(tief: Bool, f: Double, q: Double, db: Double, sr: Double) {
        let A = pow(10, db / 40), w0 = 2 * Double.pi * f / sr, cw = cos(w0)
        let sa = sqrt(2 * A) * sin(w0) / (2 * q)
        let nb0, nb1, nb2, a0, na1, na2: Double
        if tief {
            nb0 = A * ((A + 1) - (A - 1) * cw + sa); nb1 = 2 * A * ((A - 1) - (A + 1) * cw); nb2 = A * ((A + 1) - (A - 1) * cw - sa)
            a0 = (A + 1) + (A - 1) * cw + sa; na1 = -2 * ((A - 1) + (A + 1) * cw); na2 = (A + 1) + (A - 1) * cw - sa
        } else {
            nb0 = A * ((A + 1) + (A - 1) * cw + sa); nb1 = -2 * A * ((A - 1) + (A + 1) * cw); nb2 = A * ((A + 1) + (A - 1) * cw - sa)
            a0 = (A + 1) - (A - 1) * cw + sa; na1 = 2 * ((A - 1) - (A + 1) * cw); na2 = (A + 1) - (A - 1) * cw - sa
        }
        b0 = nb0 / a0; b1 = nb1 / a0; b2 = nb2 / a0; a1 = na1 / a0; a2 = na2 / a0
    }

    mutating func schritt(_ x: Double, _ k: Int) -> Double {
        let i = 2 * k
        let y = b0 * x + z[i]
        z[i] = b1 * x - a1 * y + z[i + 1]
        z[i + 1] = b2 * x - a2 * y
        return y
    }
}

/// Nachbau von ffmpeg acompressor (RMS, abwärts, weiches Knie 2,83), liefert den Verstärkungsfaktor.
private struct KrKompressor {
    let thres, adjStart, kneeStart, kneeStop, compStop, ac, rc, ratio, makeup: Double
    var slide = 0.0

    init(thr: Double, ratio: Double, att: Double, rel: Double, makeup: Double, sr: Double) {
        let knee = 2.82843
        let t = log(thr)
        let ls = thr / sqrt(knee), le = thr * sqrt(knee)
        thres = t
        adjStart = ls * ls
        kneeStart = log(ls); kneeStop = log(le)
        compStop = (log(le) - t) / ratio + t
        ac = min(1, 1 / (att * sr / 4000))
        rc = min(1, 1 / (rel * sr / 4000))
        self.ratio = ratio; self.makeup = makeup
    }

    mutating func gain(_ x: Double) -> Double {
        let a = x * x
        slide += (a - slide) * (a > slide ? ac : rc)
        guard slide > 0, slide > adjStart else { return makeup }
        let slope = 0.5 * log(slide)
        var g = (slope - thres) / ratio + thres
        if slope < kneeStop {
            let x0 = kneeStart, w = kneeStop - x0, t = (slope - x0) / w
            let p0 = kneeStart, p1 = compStop, m0 = w, m1 = w / ratio
            g = (2 * p0 + m0 - 2 * p1 + m1) * t * t * t + (-3 * p0 - 2 * m0 + 3 * p1 - m1) * t * t + m0 * t + p0
        }
        return exp(g - slope) * makeup
    }
}

final class KlangraumKern {
    private let sr: Double
    private var bass = KrShelf(), hoehen = KrShelf()
    private var km: KrKompressor, ks: KrKompressor
    private var s = 0.0, sGesetzt = -1.0
    private var mm = 0.0, sd = 1.0, sm = 0.0, trim = 1.0

    init(sampleRate: Double) {
        sr = sampleRate
        km = KrKompressor(thr: 0.002, ratio: 4, att: 10, rel: 250, makeup: 6, sr: sampleRate)
        ks = KrKompressor(thr: 0.001, ratio: 6, att: 5, rel: 200, makeup: 10, sr: sampleRate)
        setze(0)
    }

    private func setze(_ st: Double) {
        sGesetzt = st
        bass.setze(tief: true, f: 110, q: 0.7, db: 6 * st, sr: sr)
        hoehen.setze(tief: false, f: 8000, q: 0.7, db: 3 * st, sr: sr)
        mm = 0.35 * st; sd = 1 + 0.41 * st; sm = 0.8 * st
        trim = pow(10, -1.6 * st / 20)
    }

    /// Verarbeitet n Samples an Ort und Stelle; l und r dürfen derselbe Zeiger sein (Mono).
    func verarbeite(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, n: Int, ziel: Float) {
        // Stärke sanft nachführen (Zeitkonstante 0,15 s wie am PC)
        s += (Double(ziel) - s) * (1 - exp(-Double(n) / (0.15 * sr)))
        if ziel == 0 && s < 0.001 { s = 0 }
        if abs(s - sGesetzt) > 0.005 || (s == 0 && sGesetzt != 0) { setze(s) }
        for i in 0..<n {
            let xl = hoehen.schritt(bass.schritt(Double(l[i]), 0), 0)
            let xr = hoehen.schritt(bass.schritt(Double(r[i]), 1), 1)
            let m = 0.5 * (xl + xr), d = 0.5 * (xl - xr)
            let m3 = m + mm * m * km.gain(m)
            let s3 = sd * d + sm * d * ks.gain(d)
            l[i] = Float((m3 + s3) * trim)
            r[i] = Float((m3 - s3) * trim)
        }
    }
}
