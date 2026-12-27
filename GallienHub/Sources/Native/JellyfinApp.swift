import SwiftUI
import UIKit

/// Womit „In Jellyfin ansehen“ öffnet. Zur Wahl steht nur, was installiert ist.
enum JellyfinApp: String, CaseIterable, Identifiable {
    case swiftfin, jellyfin, hub

    static let schluessel = "gallienHub.jellyfinApp"

    var id: String { rawValue }

    var name: String {
        switch self {
        case .swiftfin: "Swiftfin"
        case .jellyfin: "Jellyfin-App"
        case .hub: "Gallien Hub"
        }
    }

    private var schema: String? {
        switch self {
        case .swiftfin: "swiftfin://"
        case .jellyfin: "org.jellyfin.expo://"
        case .hub: nil
        }
    }

    @MainActor var vorhanden: Bool {
        guard let schema, let url = URL(string: schema) else { return true }
        return UIApplication.shared.canOpenURL(url)
    }

    @MainActor static var auswahl: [JellyfinApp] { allCases.filter { $0.vorhanden } }

    /// Die gemerkte Wahl, sonst die beste installierte App.
    @MainActor static var gewaehlt: JellyfinApp {
        let gemerkt = UserDefaults.standard.string(forKey: schluessel).flatMap { JellyfinApp(rawValue: $0) }
        if let gemerkt, gemerkt.vorhanden { return gemerkt }
        return auswahl.first ?? .hub
    }
}

struct JellyfinAppWahl: View {
    @State private var wahl = JellyfinApp.gewaehlt

    var body: some View {
        Picker("Jellyfin öffnen in", selection: $wahl) {
            ForEach(JellyfinApp.auswahl) { Text($0.name).tag($0) }
        }
        .onChange(of: wahl) { _, neu in UserDefaults.standard.set(neu.rawValue, forKey: JellyfinApp.schluessel) }
    }
}
