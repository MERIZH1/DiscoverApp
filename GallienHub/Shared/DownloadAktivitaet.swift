import ActivityKit
import Foundation

/// Laufende Downloads als Live-Aktivität auf dem Sperrbildschirm und in der
/// Dynamic Island. Die App aktualisiert sie, solange sie läuft; dazwischen
/// zählen Balken und Restzeit anhand der geschätzten Endzeit selbst weiter.
struct DownloadAktivitaet: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var titel: String
        /// Aufträge in der Schlange, der aktuelle mitgezählt.
        var anzahl: Int
        /// Fortschritt des aktuellen Auftrags, 0–100.
        var prozent: Double
        var tempo: String
        var pausiert: Bool
        /// Geschätzter Beginn und Ende des aktuellen Auftrags — daraus
        /// zeichnet das System den Balken ohne weitere Updates.
        var beginn: Date?
        var ende: Date?
        var abgeschlossen: Bool
        /// „Wird entpackt“ und Ähnliches, sobald nichts mehr lädt.
        var phase: String?
    }
}
