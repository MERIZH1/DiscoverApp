import Foundation
import MetricKit

/// Nimmt Absturz- und Hängerberichte von iOS (MetricKit) entgegen. iOS
/// liefert sie höchstens einmal am Tag, oft beim nächsten Start nach dem
/// Absturz. Sie warten hier, bis die App sie an den Hub schicken kann —
/// auf den eigenen Server statt zu Apple.
final class Absturzberichte: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    static let shared = Absturzberichte()

    static var ordner: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("diagnosen", isDirectory: true)
    }

    func starten() {
        MXMetricManager.shared.add(self)
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        try? FileManager.default.createDirectory(at: Self.ordner, withIntermediateDirectories: true)
        for payload in payloads {
            let datei = Self.ordner.appendingPathComponent("\(UUID().uuidString).json")
            try? payload.jsonRepresentation().write(to: datei, options: .atomic)
        }
    }

    /// Wartende Berichte, älteste zuerst.
    static func offene() -> [URL] {
        let dateien = (try? FileManager.default.contentsOfDirectory(at: ordner, includingPropertiesForKeys: [.creationDateKey])) ?? []
        return dateien
            .filter { $0.pathExtension == "json" }
            .sorted { a, b in
                let da = (try? a.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                let db = (try? b.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                return da < db
            }
    }
}

/// Was der Hub über bisherige Berichte weiß.
struct DiagnoseListe: Decodable {
    let berichte: [Bericht]

    struct Bericht: Decodable {
        let zeit: Int?
        let funde: [Fund]
    }

    struct Fund: Decodable {
        let art: String
        let absturz: Bool
    }

    var satz: String {
        let funde = berichte.flatMap(\.funde)
        let abstuerze = funde.filter(\.absturz).count
        let andere = funde.count - abstuerze
        if funde.isEmpty { return "Keine Abstürze" }
        var teile: [String] = []
        if abstuerze > 0 { teile.append(abstuerze == 1 ? "1 Absturz" : "\(abstuerze) Abstürze") }
        if andere > 0 { teile.append(andere == 1 ? "1 Hänger" : "\(andere) Hänger") }
        return teile.joined(separator: ", ")
    }
}
