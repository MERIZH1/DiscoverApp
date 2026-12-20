import ActivityKit
import Foundation
import UIKit

/// Startet, aktualisiert und beendet die Download-Anzeige auf dem Sperrbildschirm.
@MainActor
enum DownloadAnzeige {
    static let schalterKey = "gallienHub.downloadsSperrbildschirm"

    static var erlaubt: Bool {
        UserDefaults.standard.object(forKey: schalterKey) as? Bool ?? true
    }

    static func aktualisiere(_ downloads: Downloads?) {
        let laufende = Activity<DownloadAktivitaet>.activities
        guard erlaubt, ActivityAuthorizationInfo().areActivitiesEnabled else {
            beendeAlle()
            return
        }
        guard let schlange = downloads?.queue,
              let auftrag = schlange.jobs?.first,
              (schlange.count ?? schlange.jobs?.count ?? 0) > 0
        else {
            // Schlange leer: noch eine Viertelstunde „fertig“ zeigen, dann weg.
            for aktivitaet in laufende where !aktivitaet.content.state.abgeschlossen {
                var stand = aktivitaet.content.state
                stand.abgeschlossen = true
                stand.prozent = 100
                stand.beginn = nil
                stand.ende = nil
                stand.anzahl = 0
                Task {
                    await aktivitaet.end(ActivityContent(state: stand, staleDate: nil),
                                         dismissalPolicy: .after(.now.addingTimeInterval(15 * 60)))
                }
            }
            return
        }

        let prozent = min(max(auftrag.percentage ?? 0, 0), 100)
        let pausiert = schlange.paused ?? false
        var beginn: Date?
        var ende: Date?
        if !pausiert, let rest = sekunden(auftrag.timeLeft ?? schlange.timeLeft), rest > 0 {
            let jetzt = Date.now
            ende = jetzt.addingTimeInterval(rest)
            // Aus Restzeit und Anteil die Gesamtdauer schätzen.
            let gesamt = prozent < 99 ? rest / (1 - prozent / 100) : rest
            beginn = jetzt.addingTimeInterval(-(gesamt - rest))
        }
        let stand = DownloadAktivitaet.ContentState(
            titel: schoen(auftrag.name ?? "Download"),
            anzahl: schlange.count ?? schlange.jobs?.count ?? 1,
            prozent: prozent,
            tempo: pausiert ? "" : (schlange.speed ?? ""),
            pausiert: pausiert,
            beginn: beginn,
            ende: ende,
            abgeschlossen: false
        )
        let inhalt = ActivityContent(state: stand, staleDate: (ende ?? .now).addingTimeInterval(30 * 60))

        if let aktivitaet = laufende.first(where: { !$0.content.state.abgeschlossen }) {
            guard wesentlichAnders(aktivitaet.content.state, stand) else { return }
            Task { await aktivitaet.update(inhalt) }
        } else if UIApplication.shared.applicationState == .active {
            // Neu anlegen geht nur im Vordergrund.
            for alt in laufende {
                Task { await alt.end(nil, dismissalPolicy: .immediate) }
            }
            _ = try? Activity.request(attributes: DownloadAktivitaet(), content: inhalt, pushType: nil)
        }
    }

    static func beendeAlle() {
        for aktivitaet in Activity<DownloadAktivitaet>.activities {
            Task { await aktivitaet.end(nil, dismissalPolicy: .immediate) }
        }
    }

    /// Nicht bei jedem Abruf neu zeichnen lassen — das System drosselt sonst.
    private static func wesentlichAnders(_ alt: DownloadAktivitaet.ContentState, _ neu: DownloadAktivitaet.ContentState) -> Bool {
        if alt.titel != neu.titel || alt.anzahl != neu.anzahl || alt.pausiert != neu.pausiert { return true }
        if abs(alt.prozent - neu.prozent) >= 2 { return true }
        switch (alt.ende, neu.ende) {
        case let (a?, b?): return abs(a.timeIntervalSince(b)) > 45
        case (nil, nil): return false
        default: return true
        }
    }

    /// „0:12:34“ oder „1:02:03:04“ (Tage) aus SABnzbd in Sekunden.
    static func sekunden(_ text: String?) -> TimeInterval? {
        guard let teile = text?.split(separator: ":").map({ Double($0) }), !teile.isEmpty, !teile.contains(nil) else { return nil }
        let faktoren: [Double] = [1, 60, 3600, 86400]
        var summe = 0.0
        for (stelle, wert) in teile.reversed().enumerated() where stelle < faktoren.count {
            summe += (wert ?? 0) * faktoren[stelle]
        }
        return summe > 0 ? summe : nil
    }

    /// „The.Odyssey.2026.German.DL.2160p…“ → „The Odyssey 2026“.
    static func schoen(_ name: String) -> String {
        let text = name.replacingOccurrences(of: ".", with: " ").replacingOccurrences(of: "_", with: " ")
        if let treffer = text.range(of: #"\b(S\d{2}E\d{2}|S\d{2}|(19|20)\d{2})\b"#, options: .regularExpression) {
            return String(text[..<treffer.upperBound])
        }
        return text
    }
}
