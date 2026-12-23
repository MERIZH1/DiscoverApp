import Foundation

// Prüft den Begrenzer aus Sources/Pegel.swift ohne App (Schritt „Begrenzer prüfen“ in simulator.yml):
// unter dem Anschlag unverändert, darüber nie über der Grenze, keine hörbaren Obertöne.
@main
struct BegrenzerTest {
    static let sr = 48000.0
    static func rechne(_ ein: [Float], faktor: Float) -> [Float] {
        let b = Begrenzer(sampleRate: sr)
        var l = ein, r = ein
        l.withUnsafeMutableBufferPointer { pl in
            r.withUnsafeMutableBufferPointer { pr in
                var i = 0
                while i < ein.count {
                    let n = min(1024, ein.count - i)
                    b.verarbeite(pl.baseAddress! + i, pr.baseAddress! + i, n: n, faktor: faktor)
                    i += n
                }
            }
        }
        precondition(l == r, "links und rechts verschieden")
        return l
    }
    static func main() {
        var fehler = 0
        func pruefe(_ ok: Bool, _ was: String) { print((ok ? "ok     " : "FEHLER ") + was); if !ok { fehler += 1 } }
        let n = Int(sr) * 2, d = Int((sr * 0.005).rounded()) - 1
        var s: UInt32 = 7
        func zz() -> Float { s = s &* 1103515245 &+ 12345; return Float(Double(s) / 4294967296 * 2 - 1) }
        let leise = (0..<n).map { _ in 0.39 * zz() }
        var o = rechne(leise, faktor: 2.5)
        var ab: Float = 0
        for i in d..<n { ab = max(ab, abs(o[i] - leise[i - d] * 2.5)) }
        pruefe(ab == 0, "unter dem Anschlag nur der Faktor, sonst unverändert")
        let laut = (0..<n).map { _ in zz() * (zz() > 0.4 ? 1 : 0.2) }
        o = rechne(laut, faktor: 2.5)
        let hoch = o.map { abs($0) }.max()!
        pruefe(hoch <= 0.985001, "nie über der Grenze: \(hoch)")
        for f in [50.0, 100, 1000] {
            o = rechne((0..<n).map { Float(sin(2 * .pi * f * Double($0) / sr)) }, faktor: 2)
            func amp(_ ff: Double) -> Double {
                var a = 0.0, b = 0.0
                for i in (n / 2)..<n { let w = 2 * .pi * ff * Double(i) / sr; a += Double(o[i]) * cos(w); b += Double(o[i]) * sin(w) }
                return (a * a + b * b).squareRoot()
            }
            let q = (2..<12).map { pow(amp(Double($0) * f), 2) }.reduce(0, +).squareRoot()
            let db = 20 * log10(q / amp(f))
            pruefe(db < -40, "\(Int(f)) Hz, 6 dB darüber: Obertöne \(Int(db)) dB")
        }
        exit(fehler == 0 ? 0 : 1)
    }
}
