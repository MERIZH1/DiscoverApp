import SwiftUI
import WebKit

/// Was der Hub zum Öffnen eines Dienstes mitgibt.
struct DienstZugang: Decodable {
    struct Jellyfin: Decodable {
        let serverId: String
        let serverName: String?
        let userId: String
        let token: String
        let deviceId: String
    }

    struct Keks: Decodable {
        let name: String
        let value: String
    }

    let kind: String?
    let url: String?
    let path: String?
    let jellyfin: Jellyfin?
    let cookie: Keks?

    func ziel(basis: URL) -> URL? {
        if let url, let adresse = URL(string: url) { return adresse }
        if let path { return URL(string: path, relativeTo: basis)?.absoluteURL }
        return nil
    }
}

/// Ein Dienst, der gerade im Browser der App offen ist.
struct OffenerDienst: Identifiable {
    let id = UUID()
    let titel: String
    let url: URL
    /// Läuft vor jeder Seite — legt die Jellyfin-Anmeldung ab.
    let skript: String?
    /// Sitzungscookie, das vor dem ersten Laden gesetzt wird (Seerr).
    let keks: HTTPCookie?

    init(titel: String, url: URL, zugang: DienstZugang? = nil) {
        self.titel = titel
        self.url = url
        skript = zugang?.jellyfin.map { Self.jellyfinSkript($0, ursprung: url.ursprung) }
        keks = zugang?.cookie.flatMap { keks in
            guard let host = url.host() else { return nil }
            return HTTPCookie(properties: [
                .name: keks.name,
                .value: keks.value,
                .domain: host,
                .path: "/",
                .expires: Date.now.addingTimeInterval(30 * 24 * 3600),
            ])
        }
    }

    /// Jellyfin merkt sich die Anmeldung im lokalen Speicher, nicht als Cookie.
    /// Das Skript legt sie dort ab, bevor Jellyfins eigener Code startet.
    static func jellyfinSkript(_ zugang: DienstZugang.Jellyfin, ursprung: String) -> String {
        let server: [String: String] = [
            "Id": zugang.serverId,
            "Name": zugang.serverName ?? "Jellyfin",
            "AccessToken": zugang.token,
            "UserId": zugang.userId,
        ]
        let serverJSON = (try? JSONSerialization.data(withJSONObject: server)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        return """
        (function () {
          if (location.origin !== \(json(ursprung))) { return; }
          try {
            var server = \(serverJSON);
            server.ManualAddress = location.origin;
            server.LocalAddress = location.origin;
            server.LastConnectionMode = 2;
            server.DateLastAccessed = Date.now();
            var daten = JSON.parse(localStorage.getItem('jellyfin_credentials') || '{}');
            daten.Servers = (daten.Servers || []).filter(function (s) { return s.Id !== server.Id; });
            daten.Servers.unshift(server);
            localStorage.setItem('jellyfin_credentials', JSON.stringify(daten));
            localStorage.setItem('_deviceId2', \(json(zugang.deviceId)));
          } catch (e) {}
        })();
        """
    }

    private static func json(_ text: String) -> String {
        (try? JSONSerialization.data(withJSONObject: text, options: .fragmentsAllowed))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
    }
}

extension URL {
    /// Wie `location.origin` im Browser: Schema, Host und Port.
    var ursprung: String {
        let teil = port.map { ":\($0)" } ?? ""
        return "\(scheme ?? "http")://\(host() ?? "")\(teil)"
    }
}

/// Zustand des Browsers für die Leisten.
@MainActor @Observable
final class BrowserZustand {
    var titel = ""
    var zurueck = false
    var vor = false
    var laedt = true
    var fortschritt = 0.0
    var adresse: URL?
    @ObservationIgnored weak var webView: WKWebView?
}

/// Dienste öffnen sich in der App statt in Safari: Die App bringt die
/// Anmeldung mit, und sie bleibt erhalten — auch wenn Safari privat surft.
struct DienstBrowser: View {
    let dienst: OffenerDienst
    @Environment(\.dismiss) private var schliessen
    @Environment(\.openURL) private var oeffnen
    @State private var zustand = BrowserZustand()

    var body: some View {
        NavigationStack {
            WebAnsicht(dienst: dienst, zustand: zustand)
                .ignoresSafeArea(edges: .bottom)
                .overlay(alignment: .top) {
                    if zustand.laedt {
                        ProgressView(value: zustand.fortschritt)
                            .progressViewStyle(.linear)
                            .tint(HubFarbe.akzent)
                    }
                }
                .navigationTitle(zustand.titel.isEmpty ? dienst.titel : zustand.titel)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Fertig", systemImage: "xmark") { schliessen() }
                    }
                    ToolbarItemGroup(placement: .bottomBar) {
                        Button("Zurück", systemImage: "chevron.backward") { zustand.webView?.goBack() }
                            .disabled(!zustand.zurueck)
                        Button("Vor", systemImage: "chevron.forward") { zustand.webView?.goForward() }
                            .disabled(!zustand.vor)
                        Spacer()
                        Button("Neu laden", systemImage: "arrow.clockwise") { zustand.webView?.reload() }
                        Button("In Safari öffnen", systemImage: "safari") {
                            oeffnen(zustand.adresse ?? dienst.url)
                        }
                    }
                }
        }
    }
}

private struct WebAnsicht: UIViewRepresentable {
    let dienst: OffenerDienst
    let zustand: BrowserZustand

    func makeCoordinator() -> Koordinator { Koordinator(zustand: zustand) }

    func makeUIView(context: Context) -> WKWebView {
        let einstellung = WKWebViewConfiguration()
        // Eigener, dauerhafter Speicher der App — getrennt von Safari.
        einstellung.websiteDataStore = .default()
        einstellung.allowsInlineMediaPlayback = true
        einstellung.mediaTypesRequiringUserActionForPlayback = []
        if let skript = dienst.skript {
            einstellung.userContentController.addUserScript(
                WKUserScript(source: skript, injectionTime: .atDocumentStart, forMainFrameOnly: true)
            )
        }
        let web = WKWebView(frame: .zero, configuration: einstellung)
        web.allowsBackForwardNavigationGestures = true
        web.isOpaque = false
        web.backgroundColor = .clear
        web.uiDelegate = context.coordinator
        context.coordinator.beobachte(web)
        zustand.webView = web

        let anfrage = URLRequest(url: dienst.url)
        if let keks = dienst.keks {
            einstellung.websiteDataStore.httpCookieStore.setCookie(keks) { [weak web] in
                MainActor.assumeIsolated { _ = web?.load(anfrage) }
            }
        } else {
            web.load(anfrage)
        }
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {}

    static func dismantleUIView(_ web: WKWebView, coordinator: Koordinator) {
        coordinator.beobachtungen.removeAll()
    }

    @MainActor
    final class Koordinator: NSObject, WKUIDelegate {
        let zustand: BrowserZustand
        var beobachtungen: [NSKeyValueObservation] = []

        init(zustand: BrowserZustand) {
            self.zustand = zustand
        }

        func beobachte(_ web: WKWebView) {
            let zustand = zustand
            beobachtungen = [
                web.observe(\.title) { web, _ in MainActor.assumeIsolated { zustand.titel = web.title ?? "" } },
                web.observe(\.canGoBack) { web, _ in MainActor.assumeIsolated { zustand.zurueck = web.canGoBack } },
                web.observe(\.canGoForward) { web, _ in MainActor.assumeIsolated { zustand.vor = web.canGoForward } },
                web.observe(\.isLoading) { web, _ in MainActor.assumeIsolated { zustand.laedt = web.isLoading } },
                web.observe(\.estimatedProgress) { web, _ in MainActor.assumeIsolated { zustand.fortschritt = web.estimatedProgress } },
                web.observe(\.url) { web, _ in MainActor.assumeIsolated { zustand.adresse = web.url } },
            ]
        }

        /// Links mit „neues Fenster“ (target=_blank) im selben Browser öffnen.
        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if navigationAction.targetFrame == nil {
                webView.load(navigationAction.request)
            }
            return nil
        }
    }
}
