import SwiftUI
import UIKit

/// App-Logo je Profil. Dieselbe Auswahl wie in der PWA und im Programm für Windows
/// (Profil bearbeiten → „App-Logo“), gespeichert als `app_logo` in `/api/me/settings`.
/// Katalog wie `static/logos/logos.json` auf dem Server. „f“ (Regenbogen) ist das Hauptsymbol
/// der App, die anderen sind alternative Symbole (`AppIcon-<id>` im Asset-Katalog).
enum AppLogo {
    static let defaultID = "f"
    static let storeKey = "appLogo"
    static let all: [(id: String, name: String)] = [
        ("f", "Regenbogen"), ("g", "Regenbogen-Verlauf"), ("h", "Pastell dunkel"), ("i", "Pastell hell"),
        ("j4", "Blau-Rosa"), ("j1", "Rosa und Blau"), ("j2", "Rosa-Blau-Verlauf"), ("j3", "Rosa-Blau je Strich"),
        ("a", "Grün"), ("b", "Weiß"), ("c", "Schwarz auf Grün"), ("d", "Cyan-Violett"), ("e", "Sonnenuntergang"),
    ]

    static func valid(_ id: String) -> Bool { all.contains { $0.id == id } }

    /// Farben der fünf Balken je Logo (wie `LOGO_BALKEN` im Web): tanzen in den Karten „Einfach hören“/„Nur Neues“.
    /// Verläufe sind an der Stelle jedes Balkens abgegriffen, „Schwarz auf Grün“ zeigt grün, „j3“ verläuft je Balken.
    static let balken: [String: [UInt]] = [
        "a": [0x1ED760, 0x1ED760, 0x1ED760, 0x1ED760, 0x1ED760],
        "b": [0xFFFFFF, 0xFFFFFF, 0xFFFFFF, 0xFFFFFF, 0xFFFFFF],
        "c": [0x1ED760, 0x1ED760, 0x1ED760, 0x1ED760, 0x1ED760],
        "d": [0x09DAFF, 0x2BB2FF, 0x4D8BFF, 0x6A70FF, 0x8755FF],
        "e": [0xFFC54C, 0xFF9855, 0xFF6A5E, 0xE4466A, 0xC92277],
        "f": [0xFF453A, 0xFF9F0A, 0xFFD60A, 0x32D74B, 0x0A84FF],
        "g": [0xFF612B, 0xFFB50A, 0x98D62A, 0x1AA5B6, 0x8767F6],
        "h": [0xFFADAD, 0xFFD6A5, 0xF6F29A, 0xCAFFBF, 0xA0C4FF],
        "i": [0xFF9AA2, 0xFFB870, 0xF2D36B, 0x86D9A2, 0x8AB4F8],
        "j1": [0xE982D6, 0x5EC6F2, 0xE982D6, 0x5EC6F2, 0xE982D6],
        "j2": [0xE185D9, 0xC590E5, 0xA99BF0, 0x88AEF1, 0x67C1F2],
        "j4": [0x5EC6F2, 0x5EC6F2, 0xA4A4E4, 0xE982D6, 0xE982D6]
    ]
    static func balkenStil(_ i: Int) -> AnyShapeStyle {
        let id = current
        if id == "j3" {
            return AnyShapeStyle(LinearGradient(colors: [Color(hex6: 0xE982D6), Color(hex6: 0xA99BF0), Color(hex6: 0x5EC6F2)],
                                                startPoint: .top, endPoint: .bottom))
        }
        let f = balken[id] ?? balken[defaultID]!
        return AnyShapeStyle(Color(hex6: f[min(max(i, 0), f.count - 1)]))
    }

    /// Meldet Wechsel und Fehler ins Server-Log (Zeilen „[BG] … logo …“), setzt AppState.
    @MainActor static var meldung: ((String) -> Void)?
    /// Wechsel, der erst beim nächsten Aktivwerden klappt (iOS wechselt nur, wenn die App vorne ist).
    @MainActor private static var wartet: String?
    @MainActor private static var versuche = 0
    /// Einmal je App-Start ins Log: was iOS meldet und was das Profil will (Fehlersuche Symbolwechsel).
    @MainActor private static var gestartet = false

    /// Zuletzt gewähltes Logo (für Ladebild und Auswahl, auch ohne Netz).
    static var current: String {
        let id = UserDefaults.standard.string(forKey: storeKey) ?? defaultID
        return valid(id) ? id : defaultID
    }

    /// Bild für die Anzeige in der App (Ladebild, Auswahl).
    static func imageName(_ id: String) -> String { "Logo-\(valid(id) ? id : defaultID)" }

    /// Symbol auf dem Home-Bildschirm setzen. iOS zeigt beim Wechsel selbst einen kurzen Hinweis,
    /// darum nur, wenn sich wirklich etwas ändert. `erzwingen` (Tippen in der Auswahl): auch dann setzen,
    /// wenn iOS meint, das Symbol sei schon richtig. Nach Neuinstallationen per Update meldet iOS teils
    /// das Hauptsymbol, zeigt aber noch ein altes. Dann geht es über einen Umweg (anderes Symbol, 1,5 s, Ziel).
    @MainActor
    static func apply(_ id: String, erzwingen: Bool = false) {
        guard valid(id) else { return }
        UserDefaults.standard.set(id, forKey: storeKey)
        let want: String? = id == defaultID ? nil : "AppIcon-\(id)"
        let ui = UIApplication.shared
        if !gestartet {
            gestartet = true
            meldung?("start soll=\(id) ist=\(ui.alternateIconName ?? "-") geht=\(ui.supportsAlternateIcons) zustand=\(ui.applicationState.rawValue)")
        }
        guard ui.supportsAlternateIcons else { meldung?("nicht-moeglich id=\(id)"); return }
        let gleich = ui.alternateIconName == want
        guard !gleich || erzwingen else { wartet = nil; return }
        // Im Hintergrund (z. B. beim Start aus dem Sperrbildschirm) lehnt iOS ab: beim nächsten Aktivwerden nachholen
        guard ui.applicationState == .active else {
            if wartet != id { meldung?("wartet id=\(id) zustand=\(ui.applicationState.rawValue)") }
            wartet = id; return
        }
        wartet = nil
        versuche += 1
        let alt = ui.alternateIconName ?? "AppIcon"
        guard gleich else { setzen(want, id: id, alt: alt); return }
        // Umweg: einmal auf ein anderes Symbol und zurück, damit iOS das Bild auf dem Home-Bildschirm neu zeichnet
        let umweg: String? = want == nil ? "AppIcon-g" : nil
        let weg = " umweg=\(umweg ?? "AppIcon")"
        ui.setAlternateIconName(umweg) { err in
            Task { @MainActor in
                if let err {
                    let ns = err as NSError
                    meldung?("fehler id=\(id) von=\(alt)\(weg) \(ns.domain) \(ns.code) \(err.localizedDescription)")
                    return
                }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard UIApplication.shared.applicationState == .active else {
                    wartet = id; meldung?("wartet id=\(id) nach-umweg"); return
                }
                setzen(want, id: id, alt: alt, weg: weg)
            }
        }
    }

    @MainActor
    private static func setzen(_ name: String?, id: String, alt: String, weg: String = "") {
        UIApplication.shared.setAlternateIconName(name) { err in
            Task { @MainActor in
                if let err {
                    let ns = err as NSError
                    meldung?("fehler id=\(id) von=\(alt)\(weg) \(ns.domain) \(ns.code) \(err.localizedDescription)")
                    if versuche < 3 { wartet = id }      // höchstens 3 Versuche je App-Start
                } else {
                    meldung?("ok id=\(id) von=\(alt)\(weg)")
                }
            }
        }
    }

    /// Beim Aktivwerden aufrufen: holt einen abgelehnten Wechsel nach.
    @MainActor
    static func nachholen() {
        if let w = wartet { apply(w) }
    }
}

/// Auswahl des App-Logos in den Einstellungen.
struct AppLogoPicker: View {
    @Binding var selected: String
    let pick: (String) -> Void
    private let cols = [GridItem(.adaptive(minimum: 56), spacing: 12)]
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("App-Logo").font(.system(size: 15)).foregroundStyle(Theme.text)
            Text("Symbol auf dem Home-Bildschirm. Gilt für dein Profil, auch am PC.")
                .font(.caption2).foregroundStyle(Theme.mute)
            LazyVGrid(columns: cols, alignment: .leading, spacing: 12) {
                ForEach(AppLogo.all, id: \.id) { logo in
                    let on = logo.id == selected
                    // Logo ohne Hintergrund auf dezenter Fläche (wie im Web); das Home-Symbol selbst hat den Grund
                    Image(AppLogo.imageName(logo.id))
                        .resizable().scaledToFit()
                        .padding(9)
                        .frame(width: 56, height: 56)
                        .background(Color.white.opacity(on ? 0.12 : 0.06), in: RoundedRectangle(cornerRadius: Ecke.mittel, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: Ecke.mittel, style: .continuous)
                            .strokeBorder(on ? Theme.accent : .clear, lineWidth: 2.5).padding(-4))
                        .contentShape(Rectangle())
                        .onTapGesture { Haptics.tap(); pick(logo.id) }
                        .accessibilityLabel(logo.name)
                        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                        .accessibilityIdentifier("logo-\(logo.id)")
                }
            }.padding(.top, 2)
        }
    }
}
