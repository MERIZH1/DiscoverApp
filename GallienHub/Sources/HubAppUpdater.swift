import Foundation
import SwiftUI
import UIKit

private struct HubUpdateResponse: Decodable {
    let available: Bool
    let version: String?
    let build: String?
    let install: String?
}

private struct HubInstallSignal: Decodable {
    let build: String
    let ts: Double
}

/// Öffnet bei einem neuen signierten Build direkt den iOS-Installationsdialog.
/// Sobald der Server den anschließenden IPA-Abruf durch Apples Installationsdienst
/// erkennt, wird die alte App auf den Homescreen geschickt.
@MainActor
final class HubAppUpdater: ObservableObject {
    static let shared = HubAppUpdater()

    struct Angebot: Equatable {
        let version: String
        let build: Int
        let url: URL
    }

    /// Liegt auf dem Server ein neuerer Build bereit?
    @Published private(set) var angebot: Angebot?

    private let offeredBuildKey = "gallienHub.updateOfferedBuild"
    private let offeredAtKey = "gallienHub.updateOfferedAt"
    private var checkInFlight = false

    private static var installedBuild: Int {
        Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0") ?? 0
    }

    private var offeredBuild: Int {
        get { UserDefaults.standard.integer(forKey: offeredBuildKey) }
        set { UserDefaults.standard.set(newValue, forKey: offeredBuildKey) }
    }

    /// Bietet ein Update von selbst an — einmal am Tag, falls man es weggetippt hat.
    func checkForUpdate() async {
        await suche()
        guard let angebot, UIApplication.shared.applicationState == .active else { return }
        let zuletzt = UserDefaults.standard.double(forKey: offeredAtKey)
        guard angebot.build != offeredBuild || Date().timeIntervalSince1970 - zuletzt > 24 * 3600 else { return }
        installiere()
    }

    /// Öffnet den Installationsdialog von iOS.
    func installiere() {
        guard let angebot else { return }
        offeredBuild = angebot.build
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: offeredAtKey)
        openInstaller(angebot.url, targetBuild: String(angebot.build))
    }

    func suche() async {
        guard !checkInFlight else { return }
        checkInFlight = true
        defer { checkInFlight = false }

        var request = URLRequest(url: HubEndpoint.updateVersionURL)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 12

        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let update = try? JSONDecoder().decode(HubUpdateResponse.self, from: data) else {
            return
        }
        guard update.available,
              let build = update.build.flatMap({ Int($0) }),
              build > Self.installedBuild,
              let url = update.install.flatMap({ URL(string: $0) }) else {
            angebot = nil
            return
        }
        angebot = Angebot(version: update.version ?? String(build), build: build, url: url)
    }

    private func openInstaller(_ url: URL, targetBuild: String) {
        Task { @MainActor in
            let baseline = await installSignal()?.ts ?? 0
            UIApplication.shared.open(url, completionHandler: nil)

            let deadline = Date().addingTimeInterval(120)
            while Date() < deadline {
                try? await Task.sleep(nanoseconds: 800_000_000)
                guard let signal = await installSignal() else { continue }
                if signal.ts > baseline + 0.001 && signal.build == targetBuild {
                    Self.suspendToHomeScreen()
                    return
                }
            }
        }
    }

    private func installSignal() async -> HubInstallSignal? {
        var request = URLRequest(url: HubEndpoint.installSignalURL)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 8
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else {
            return nil
        }
        return try? JSONDecoder().decode(HubInstallSignal.self, from: data)
    }

    private static func suspendToHomeScreen() {
        let selector = NSSelectorFromString("suspend")
        if UIApplication.shared.responds(to: selector) {
            _ = UIApplication.shared.perform(selector)
        }
    }
}
