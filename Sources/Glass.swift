import SwiftUI

// MARK: - Liquid Glass nach Apples Regeln (22.12.2026, Ziel von Max für beide Apps)
//
// - Glas nur für Bedienung, die über dem Inhalt schwebt (Leisten, runde Knöpfe, Meldungen), nie für Inhalt.
// - Nie Glas auf Glas: In einer Leiste aus Glas stehen die Symbole ohne eigene Fläche.
// - Wo iOS einen fertigen Baustein hat (Tab-Leiste, Mini-Player, Titelleiste, Suche, Blatt), den nehmen.
// - Farbe nur für die eine Hauptaktion.

/// Feste Stufen für Ecken. Knöpfe und Felder sind Kapseln, runde Bilder Kreise.
enum Ecke {
    static let klein: CGFloat = 6       // Cover in Zeilen
    static let mittel: CGFloat = 12     // große Cover, Karten, Kacheln
    static let gross: CGFloat = 20      // Gruppen und Tafeln
}

extension View {
    /// Eigener Knopf aus Glas, gibt unter dem Finger nach.
    func glasKnopf(_ form: some Shape, tint: Color? = nil) -> some View {
        glassEffect(.regular.tint(tint).interactive(), in: form)
    }

    /// Runder Symbolknopf.
    func glasKreis(_ mass: CGFloat = 40) -> some View {
        frame(width: mass, height: mass).glasKnopf(Circle()).contentShape(Circle())
    }

    /// Die eine Hauptaktion: getöntes Glas, dunkle Schrift.
    func glasHaupt(_ form: some Shape) -> some View {
        foregroundStyle(.black).glasKnopf(form, tint: Theme.accent)
    }
    func glasHaupt() -> some View { glasHaupt(Capsule()) }

    /// Kurze Meldung, schwebt über dem Inhalt.
    func meldung() -> some View {
        font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 18).padding(.vertical, 12)
            .glassEffect(.regular, in: Capsule())
            .padding(.horizontal, 24)
    }

    /// Halbe Blätter sind bei iOS durchsichtiges Glas. Über Listen schienen Cover und Symbole von darunter zwischen
    /// den Zeilen durch (23.12.2026), darum dichtes Material.
    func blattGrund() -> some View { presentationBackground(.ultraThickMaterial) }

    /// Der Inhalt läuft hinter Mini-Player und Tab-Leiste ins Dunkle. Sonst ragen Cover neben den runden Enden der
    /// Leisten heraus und Titel stehen hinter den Symbolen (23.12.2026).
    func leistenVerlauf() -> some View {
        overlay {
            GeometryReader { g in
                LinearGradient(stops: [.init(color: .black.opacity(0), location: 0),
                                       .init(color: .black.opacity(0.6), location: 0.13),
                                       .init(color: .black.opacity(0.85), location: 0.28),
                                       .init(color: .black.opacity(0.95), location: 1)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: g.safeAreaInsets.bottom + 20)
                    .offset(y: g.size.height - 20)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    /// Knopf, der beim Auswählen unten über der Liste schwebt: Die Zeilen dahinter laufen ins Dunkle.
    func schwebtUnten() -> some View {
        frame(maxWidth: .infinity).padding(.top, 34).padding(.bottom, 16)
            .background(LinearGradient(colors: [.black.opacity(0), .black.opacity(0.85), .black.opacity(0.9)],
                                       startPoint: .top, endPoint: .bottom).allowsHitTesting(false))
    }

    /// Mini-Player an der Tab-Leiste, wie in Apples Musik-App: sitzt darüber und rutscht beim Scrollen in die Leiste.
    @ViewBuilder
    func miniPlayer<Leiste: View>(an: Bool, @ViewBuilder leiste: () -> Leiste) -> some View {
        if #available(iOS 26.1, *) {
            tabViewBottomAccessory(isEnabled: an, content: leiste)
        } else {
            tabViewBottomAccessory(content: leiste)
        }
    }
}
