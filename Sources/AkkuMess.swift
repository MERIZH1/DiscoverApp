import UIKit

/// Wie viel Strom kostet Discover im Hintergrund wirklich? Eine Zeile an den eigenen Server, wenn die App nach
/// mindestens 5 Minuten wieder sichtbar wird: Minuten, davon mit Ton, Rechenzeit der App, Akkustand vorher und nachher.
@MainActor
final class AkkuMess {
    static let shared = AkkuMess()
    var ton = 0.0                       // Sekunden mit laufendem Ton, zählt der Player
    private var start: (zeit: Date, cpu: Double, akku: Int, ton: Double)?

    private static var cpu: Double {
        var r = rusage()
        guard getrusage(RUSAGE_SELF, &r) == 0 else { return 0 }
        return Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1_000_000
    }
    private static var akku: Int {
        UIDevice.current.isBatteryMonitoringEnabled = true
        return Int((UIDevice.current.batteryLevel * 100).rounded())
    }

    func hinten() { start = (Date(), Self.cpu, Self.akku, ton) }

    func vorn() -> String? {
        guard let s = start else { return nil }
        start = nil
        let min = Date().timeIntervalSince(s.zeit) / 60
        guard min >= 5 else { return nil }
        let laedt = [.charging, .full].contains(UIDevice.current.batteryState)
        return String(format: "min=%.0f ton=%.0f cpu=%.1fs akku=%d>%d laedt=%d", min, (ton - s.ton) / 60,
                      Self.cpu - s.cpu, s.akku, Self.akku, laedt ? 1 : 0)
    }
}
