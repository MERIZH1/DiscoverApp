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
        // Antwortet SABnzbd gerade nicht, heißt das nicht „fertig“.
        guard let downloads, downloads.available != false else { return }
        if (downloads.queue?.count ?? 0) == 0, let arbeit = downloads.verarbeitet.first(where: { !$0.haengt }) {
            zeige(DownloadAktivitaet.ContentState(
                titel: titel(arbeit.title, arbeit.subtitle, arbeit.name),
                anzahl: downloads.verarbeitet.count,
                prozent: arbeit.progress ?? 0,
                tempo: "",
                pausiert: false,
                abgeschlossen: false,
                phase: arbeit.label ?? "Wird entpackt"
            ), veraltet: .now.addingTimeInterval(30 * 60))
            return
        }
        guard let schlange = downloads.queue,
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
                stand.phase = nil
                let kennung = aktivitaet.id
                let schluss = stand
                Task { await beende(kennung, stand: schluss, nach: 15 * 60) }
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
            titel: titel(auftrag.title, auftrag.subtitle, auftrag.name),
            anzahl: schlange.count ?? schlange.jobs?.count ?? 1,
            prozent: prozent,
            tempo: pausiert ? "" : Format.tempo(schlange.speed),
            pausiert: pausiert,
            beginn: beginn,
            ende: ende,
            abgeschlossen: false
        )
        zeige(stand, veraltet: (ende ?? .now).addingTimeInterval(30 * 60))
    }

    private static func titel(_ titel: String?, _ unter: String?, _ name: String?) -> String {
        guard let titel, !titel.isEmpty else { return schoen(name ?? "Download") }
        return [titel, unter ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Aktualisiert die laufende Anzeige oder legt eine neue an.
    private static func zeige(_ stand: DownloadAktivitaet.ContentState, veraltet: Date) {
        let laufende = Activity<DownloadAktivitaet>.activities
        if let aktivitaet = laufende.first(where: { !$0.content.state.abgeschlossen }) {
            guard wesentlichAnders(aktivitaet.content.state, stand) else { return }
            let kennung = aktivitaet.id
            Task { await zeige(kennung, stand: stand, veraltet: veraltet) }
        } else if UIApplication.shared.applicationState == .active {
            // Neu anlegen geht nur im Vordergrund.
            for kennung in laufende.map(\.id) {
                Task { await beende(kennung, stand: nil, nach: nil) }
            }
            _ = try? Activity.request(attributes: DownloadAktivitaet(), content: ActivityContent(state: stand, staleDate: veraltet), pushType: nil)
        }
    }

    static func beendeAlle() {
        for kennung in Activity<DownloadAktivitaet>.activities.map(\.id) {
            Task { await beende(kennung, stand: nil, nach: nil) }
        }
    }

    // `Activity` ist nicht Sendable — deshalb holen sich diese Helfer die
    // Aktivität selbst, statt sie vom MainActor herübergereicht zu bekommen.
    nonisolated private static func beende(_ kennung: String, stand: DownloadAktivitaet.ContentState?, nach sekunden: TimeInterval?) async {
        for aktivitaet in Activity<DownloadAktivitaet>.activities where aktivitaet.id == kennung {
            let regel: ActivityUIDismissalPolicy = sekunden.map { .after(.now.addingTimeInterval($0)) } ?? .immediate
            await aktivitaet.end(stand.map { ActivityContent(state: $0, staleDate: nil) }, dismissalPolicy: regel)
        }
    }

    nonisolated private static func zeige(_ kennung: String, stand: DownloadAktivitaet.ContentState, veraltet: Date) async {
        for aktivitaet in Activity<DownloadAktivitaet>.activities where aktivitaet.id == kennung {
            await aktivitaet.update(ActivityContent(state: stand, staleDate: veraltet))
        }
    }

    /// Nicht bei jedem Abruf neu zeichnen lassen — das System drosselt sonst.
    private static func wesentlichAnders(_ alt: DownloadAktivitaet.ContentState, _ neu: DownloadAktivitaet.ContentState) -> Bool {
        if alt.titel != neu.titel || alt.phase != neu.phase || alt.anzahl != neu.anzahl || alt.pausiert != neu.pausiert { return true }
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
