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
    var fehler: String?
    @ObservationIgnored var gescheitert: URL?
    @ObservationIgnored weak var webView: WKWebView?

    /// Nach einem Fehler steht im Browser keine Seite, die er selbst neu laden könnte.
    func neuLaden(sonst: URL) {
        guard let webView else { return }
        if fehler == nil, webView.url != nil {
            webView.reload()
        } else {
            fehler = nil
            webView.load(URLRequest(url: gescheitert ?? sonst))
        }
    }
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
                .overlay {
                    if let fehler = zustand.fehler {
                        ContentUnavailableView {
                            Label("\(dienst.titel) lädt nicht", systemImage: "wifi.exclamationmark")
                        } description: {
                            Text(fehler)
                        } actions: {
                            Button("Nochmal versuchen") { zustand.neuLaden(sonst: dienst.url) }.buttonStyle(.glass)
                        }
                        .background(Color(.systemBackground))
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
                        Button("Neu laden", systemImage: "arrow.clockwise") { zustand.neuLaden(sonst: dienst.url) }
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
        web.navigationDelegate = context.coordinator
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
    final class Koordinator: NSObject, WKUIDelegate, WKNavigationDelegate {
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

        // MARK: Laden

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            zustand.fehler = nil
            zustand.gescheitert = nil
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
            merke(error)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
            merke(error)
        }

        /// iOS beendet Webseiten im Hintergrund, wenn der Speicher knapp wird — zurück bliebe eine leere Seite.
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            webView.reload()
        }

        private func merke(_ error: any Error) {
            let fehler = error as NSError
            // Abgebrochen (neue Seite gewählt) oder von WebKit selbst umgeleitet: kein Fehler.
            guard fehler.domain == NSURLErrorDomain, fehler.code != NSURLErrorCancelled else { return }
            zustand.gescheitert = fehler.userInfo[NSURLErrorFailingURLErrorKey] as? URL
            zustand.fehler = error.localizedDescription
        }

        /// Adressen wie „mailto:“ oder „jellyfin://“ gehören einer anderen App.
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = navigationAction.request.url, let schema = url.scheme?.lowercased(),
                  !["http", "https", "about", "blob", "data", "javascript", "file"].contains(schema) else { return .allow }
            draussen(url)
            return .cancel
        }

        /// Dateien, die sich nicht anzeigen lassen, lädt Safari herunter.
        func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
            guard !navigationResponse.canShowMIMEType, navigationResponse.isForMainFrame,
                  let url = navigationResponse.response.url, url.scheme?.hasPrefix("http") == true else { return .allow }
            draussen(url)
            return .cancel
        }

        private func draussen(_ url: URL) {
            UIApplication.shared.open(url)
        }

        // MARK: Rückfragen der Seite

        // Ohne diese drei verpufft jedes „Wirklich löschen?“ einer Webseite still.

        func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo) async {
            _ = await frage(webView, message, abbrechen: false)
        }

        func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo) async -> Bool {
            await frage(webView, message, abbrechen: true) != nil
        }

        func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                     initiatedByFrame frame: WKFrameInfo) async -> String? {
            await frage(webView, prompt, abbrechen: true, vorgabe: defaultText ?? "")
        }

        /// `nil` heißt abgebrochen.
        private func frage(_ web: WKWebView, _ text: String, abbrechen: Bool, vorgabe: String? = nil) async -> String? {
            var glied: UIResponder? = web
            while let naechstes = glied, !(naechstes is UIViewController) { glied = naechstes.next }
            guard let seite = glied as? UIViewController, seite.presentedViewController == nil else { return nil }
            return await withCheckedContinuation { antwort in
                let blatt = UIAlertController(title: nil, message: text, preferredStyle: .alert)
                if let vorgabe { blatt.addTextField { $0.text = vorgabe } }
                if abbrechen {
                    blatt.addAction(UIAlertAction(title: "Abbrechen", style: .cancel) { _ in antwort.resume(returning: nil) })
                }
                blatt.addAction(UIAlertAction(title: "OK", style: .default) { [weak blatt] _ in
                    antwort.resume(returning: blatt?.textFields?.first?.text ?? "")
                })
                seite.present(blatt, animated: true)
            }
        }
    }
}
