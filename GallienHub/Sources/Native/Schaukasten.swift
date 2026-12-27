#if DEBUG
import SwiftUI
import UIKit

/// Nur für den Prüflauf: öffnet jede Unterseite direkt (`-seite strom`) und
/// rollt auf Zuruf weiter, damit auch das Untere fotografiert wird.
struct Schaukasten: View {
    @Environment(HubStore.self) private var hub
    let seite: String
    @State private var serie = TitelModell(ziel: TitelZiel(quelle: "sonarr", arrId: 7, titel: "Leuchtfeuer"))

    static var gewuenscht: String? { UserDefaults.standard.string(forKey: "seite") }

    private var dienst: Container? { hub.container.first { $0.name == "jellyfin" } ?? hub.container.first }

    var body: some View {
        switch seite {
        case "anfrage": AnfrageAnsicht()
        case "profil": ProfilAnsicht()
        case "releases":
            ReleaseAuswahl(titel: "Leuchtfeuer", quelle: "sonarr", arrId: 7, ziele: [Suchziel(id: "season:1", label: "Staffel 1")])
        default: NavigationStack { inhalt }
        }
    }

    @ViewBuilder private var inhalt: some View {
        switch seite {
        case "verwaltung": ServerVerwaltung()
        case "sicherheit": SicherheitAnsicht()
        case "strom": StromAnsicht()
        case "netzwerk": NetzwerkAnsicht()
        case "backup": SicherungsAnsicht()
        case "wiederherstellen": WiederherstellenAnsicht()
        case "platten": PlattenAnsicht()
        case "aufraeumen": AufraeumenAnsicht()
        case "landkarte": LandkartenAnsicht()
        case "aktivitaet": AktivitaetsAnsicht()
        case "nachtwartung": NachtwartungAnsicht()
        case "aenderungen": AenderungenAnsicht()
        case "protokollsuche": ProtokollSuche()
        case "konsole": KonsoleAnsicht()
        case "konten": KontenAnsicht()
        case "watchtower": WatchtowerAnsicht()
        case "stacks": StapelAnsicht()
        case "neuerdienst": NeuerDienstAnsicht()
        case "kalender": KalenderAnsicht()
        case "film": TitelDetail(ziel: TitelZiel(quelle: "radarr", arrId: 9, titel: "Sternenstaub"))
        case "staffel":
            StaffelAnsicht(modell: serie, nummer: 1).task { await serie.laden(hub) }
        case "dienst": if let dienst { DienstDetail(dienstID: dienst.id) }
        case "dienstprotokoll": if let dienst { ProtokollAnsicht(dienst: dienst) }
        case "diensteinstellungen": DienstEinstellungenAnsicht(name: "jellyfin", titel: "Jellyfin")
        case "compose": ComposeAbschnittAnsicht(name: "jellyfin", titel: "Jellyfin")
        case "app":
            Group { if let app = hub.katalog?.apps.first { KatalogDetail(app: app) } else { ProgressView() } }
                .task { await hub.ladeKatalog() }
        default: Text(verbatim: "Unbekannte Seite: \(seite)")
        }
    }

    static func hoereAufRollen() {
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), nil, { _, _, _, _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { Schaukasten.rolle() } }
        }, "com.gallien.hub.rollen" as CFString, nil, .deliverImmediately)
    }

    /// Schiebt die höchste rollbare Fläche des vordersten Fensters weiter.
    @MainActor private static func rolle() {
        func flaechen(_ ansicht: UIView) -> [UIScrollView] {
            ansicht.subviews.reduce(into: (ansicht as? UIScrollView).map { [$0] } ?? []) { $0 += flaechen($1) }
        }
        let fenster = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        guard var oberste = fenster?.rootViewController else { return }
        while let weiter = oberste.presentedViewController { oberste = weiter }
        let ziel = flaechen(oberste.view)
            .filter { $0.window != nil && !$0.isHidden && $0.contentSize.height > $0.bounds.height + 20 }
            .max { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }
        guard let ziel else { return }
        let ende = ziel.contentSize.height + ziel.adjustedContentInset.bottom - ziel.bounds.height
        ziel.setContentOffset(CGPoint(x: ziel.contentOffset.x, y: min(ziel.contentOffset.y + ziel.bounds.height * 0.7, ende)), animated: false)
    }
}
#endif
