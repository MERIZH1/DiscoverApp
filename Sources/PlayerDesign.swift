import SwiftUI
import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins

// Player-Gestaltung (22.12.2026, Wunsch Max): weichgezeichnetes Cover als Hintergrund und großer, mitlaufender Songtext.

/// Weichgezeichnetes Cover über den ganzen Schirm. Der Weichzeichner läuft einmal je Cover auf einem kleinen Bild,
/// danach ist es ein normales Foto und kostet beim Abspielen nichts.
struct CoverHintergrund: View {
    let url: String?
    @State private var bild: UIImage?
    @State private var dunkler = 0.5

    var body: some View {
        ZStack {
            Theme.elev
            if let bild {
                Image(uiImage: bild).resizable().interpolation(.high).scaledToFill()
                    .id(ObjectIdentifier(bild)).transition(.opacity)
            }
            LinearGradient(colors: [.black.opacity(dunkler), .black.opacity(min(0.8, dunkler + 0.16))],
                           startPoint: .top, endPoint: .bottom)
        }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .clipped()
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: url) {
            guard let u = Self.adresse(url), let cover = await ImageLoader.shared.load(u, pixels: 300) else { return }
            let fertig = await Task.detached(priority: .userInitiated) { Self.rechnen(cover) }.value
            guard !Task.isCancelled, let fertig else { return }
            withAnimation(.easeInOut(duration: 0.6)) { bild = fertig.bild; dunkler = fertig.dunkler }
        }
    }

    private static func adresse(_ s: String?) -> URL? {
        guard let s, !s.isEmpty else { return nil }
        if s.hasPrefix("http") { return URL(string: s.replacingOccurrences(of: "ab67616d0000b273", with: "ab67616d00001e02")) }
        return URL(string: ImageBase.url + (s.hasPrefix("/") ? s : "/" + s))
    }

    /// Weichzeichnen, kräftigere Farben, dazu die nötige Abdunklung: Auf hellen Covern wäre weiße Schrift sonst nicht lesbar.
    nonisolated private static func rechnen(_ cover: UIImage) -> (bild: UIImage, dunkler: Double)? {
        guard let cg = cover.cgImage else { return nil }
        let ein = CIImage(cgImage: cg)
        let mass = 160 / max(1, min(ein.extent.width, ein.extent.height))
        let klein = ein.transformed(by: CGAffineTransform(scaleX: mass, y: mass))
        let weich = CIFilter.gaussianBlur()
        weich.inputImage = klein.clampedToExtent()
        weich.radius = 17
        let farbe = CIFilter.colorControls()
        farbe.inputImage = weich.outputImage
        farbe.saturation = 1.45
        farbe.brightness = 0
        farbe.contrast = 1
        let ctx = CIContext(options: [.cacheIntermediates: false])
        guard let aus = farbe.outputImage?.cropped(to: klein.extent),
              let fertig = ctx.createCGImage(aus, from: klein.extent) else { return nil }
        var px = [UInt8](repeating: 0, count: 4)
        if let punkt = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                 space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            punkt.interpolationQuality = .medium
            punkt.draw(fertig, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        let hell = (0.299 * Double(px[0]) + 0.587 * Double(px[1]) + 0.114 * Double(px[2])) / 255
        return (UIImage(cgImage: fertig), 0.22 + 0.4 * hell)
    }
}

/// Songtext im Player: große Zeilen, die gesungene steht weiß in der Mitte und läuft mit. Antippen springt dorthin.
/// Wer selbst scrollt, wird 4 Sekunden lang nicht weggezogen.
struct LyricsView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var player: PlayerController
    @EnvironmentObject var clock: PlaybackClock
    @Environment(\.accessibilityReduceMotion) private var ruhig
    @State private var lines: [(t: Double, s: String)] = []   // synced LRC
    @State private var plain = ""
    @State private var laedt = true
    @State private var hasSynced = false
    @State private var selbstBis = Date.distantPast

    private var currentIndex: Int {
        guard hasSynced else { return -1 }
        var idx = -1
        for (i, l) in lines.enumerated() { if l.t <= clock.time + 0.2 { idx = i } else { break } }
        return idx
    }

    var body: some View {
        let jetzt = currentIndex
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    if hasSynced {
                        VStack(alignment: .leading, spacing: 20) {
                            ForEach(Array(lines.enumerated()), id: \.offset) { i, l in
                                if !l.s.isEmpty { zeile(l, abstand: abs(i - jetzt), aktiv: i == jetzt).id(i) }
                            }
                        }
                        .padding(.top, geo.size.height * 0.3).padding(.bottom, geo.size.height * 0.55)
                    } else if laedt {
                        ProgressView().tint(.white).frame(maxWidth: .infinity).padding(.top, geo.size.height * 0.4)
                    } else {
                        Text(plain).font(.system(size: 22, weight: .semibold)).foregroundStyle(.white.opacity(0.92)).lineSpacing(7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 34).padding(.bottom, 70)
                    }
                }
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.12),
                                             .init(color: .black, location: 0.84), .init(color: .clear, location: 1)],
                                     startPoint: .top, endPoint: .bottom))
                .onScrollPhaseChange { _, neu in if neu == .interacting { selbstBis = Date().addingTimeInterval(4) } }
                .onChange(of: jetzt) { _, i in folgen(proxy, i, weich: true) }
                .onChange(of: hasSynced) { _, an in
                    // Erst nach dem Aufbau der Zeilen, sonst kennt der Scroller sie noch nicht
                    if an { Task { @MainActor in folgen(proxy, currentIndex, weich: false) } }
                }
            }
        }
        .accessibilityIdentifier("player.songtext.zeilen")
        .task(id: player.current?.id) { await load() }
    }

    private func zeile(_ l: (t: Double, s: String), abstand: Int, aktiv: Bool) -> some View {
        Text(l.s)
            .font(.system(size: 30, weight: .bold))
            .foregroundStyle(.white.opacity(aktiv ? 1 : (abstand == 1 ? 0.5 : 0.34)))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, 18)
            .scaleEffect(aktiv && !ruhig ? 1.04 : 1, anchor: .leading)
            .animation(ruhig ? nil : .easeOut(duration: 0.3), value: aktiv)
            .contentShape(Rectangle())
            .onTapGesture { selbstBis = .distantPast; player.seek(l.t); Haptics.tap() }
            .accessibilityAddTraits(aktiv ? .isSelected : [])
    }

    private func folgen(_ proxy: ScrollViewProxy, _ i: Int, weich: Bool) {
        guard hasSynced, i >= 0, Date() >= selbstBis else { return }
        let ziel = UnitPoint(x: 0.5, y: 0.4)
        if weich && !ruhig { withAnimation(.smooth(duration: 0.45)) { proxy.scrollTo(i, anchor: ziel) } } else { proxy.scrollTo(i, anchor: ziel) }
    }

    private func load() async {
        hasSynced = false; lines = []; plain = ""; laedt = true; selbstBis = .distantPast
        defer { if !Task.isCancelled { laedt = false } }
        guard let t = player.current else { plain = "Kein Song"; return }
        // Echte Audio-Laenge der LAUFENDEN Quelle abwarten (wie die PWA) -> trifft die
        // richtig getimte LRC-Version. clock.duration wird erst gesetzt, wenn das Item
        // geladen ist; bis ~2s warten, sonst Metadaten-Laenge als Fallback.
        var dur = clock.duration
        if dur <= 1 {
            for _ in 0..<20 {
                try? await Task.sleep(nanoseconds: 100_000_000)
                if Task.isCancelled || player.current?.id != t.id { return }       // Song gewechselt -> abbrechen
                if clock.duration > 1 { break }
            }
            dur = clock.duration
        }
        if dur <= 1 { dur = t.durationSec }                      // Fallback: Metadaten-Laenge
        let ly = try? await app.api.lyrics(title: t.name, artist: t.artist, duration: Int(dur))
        guard !Task.isCancelled, player.current?.id == t.id else { return }
        guard let ly else { plain = "Kein Songtext gefunden"; return }
        if let synced = ly.synced, !synced.isEmpty {
            let parsed = Self.parseLRC(synced)
            if parsed.count > 2 { lines = parsed; hasSynced = true; return }
        }
        plain = (ly.lyrics?.isEmpty == false) ? ly.lyrics! :
                (ly.instrumental == true ? "Instrumental" : "Kein Songtext gefunden")
    }

    /// LRC parsen: [mm:ss.xx] Text  (mehrere Stamps pro Zeile moeglich).
    private static func parseLRC(_ lrc: String) -> [(t: Double, s: String)] {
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
