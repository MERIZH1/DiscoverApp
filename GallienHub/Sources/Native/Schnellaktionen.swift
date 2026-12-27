import UIKit

// Schnellaktionen beim langen Drücken auf das App-Symbol (Info.plist:
// UIApplicationShortcutItems). Der Typ jeder Aktion ist ein gallienhub://-Link.

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     configurationForConnecting sitzung: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        // Kaltstart über eine Schnellaktion: Der Link wartet, bis die App steht.
        if let eintrag = options.shortcutItem { Schnellaktion.ausloesen(eintrag) }
        let konfiguration = UISceneConfiguration(name: nil, sessionRole: sitzung.role)
        konfiguration.delegateClass = SzenenDelegate.self
        return konfiguration
    }
}

final class SzenenDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(_ windowScene: UIWindowScene,
                     performActionFor eintrag: UIApplicationShortcutItem,
                     completionHandler: @escaping (Bool) -> Void) {
        Schnellaktion.ausloesen(eintrag)
        completionHandler(true)
    }
}

@MainActor
enum Schnellaktion {
    private static var wartend: URL?
    private static var empfaenger: ((URL) -> Void)?

    static func ausloesen(_ eintrag: UIApplicationShortcutItem) {
        if let link = URL(string: eintrag.type) { ausloesen(link) }
    }

    /// Auch für Kurzbefehle, die die App öffnen.
    static func ausloesen(_ link: URL) {
        if let empfaenger { empfaenger(link) } else { wartend = link }
    }

    /// Die App meldet sich als Empfänger; ein wartender Link kommt sofort.
    static func verbinden(_ neu: @escaping (URL) -> Void) {
        empfaenger = neu
        if let link = wartend {
            wartend = nil
            neu(link)
        }
    }
}
