import Combine
import UIKit
import WebKit

enum HubAuthenticationError: LocalizedError, Equatable {
    case invalidCallback
    case couldNotStart
    case cancelled

    var errorDescription: String? {
        switch self {
        case .invalidCallback:
            "Die Anmeldung lieferte kein gültiges Einmal-Ticket."
        case .couldNotStart:
            "Der Anmeldedialog konnte nicht geöffnet werden."
        case .cancelled:
            "Anmeldung abgebrochen."
        }
    }
}

/// Anmeldung beim Hub über Authentik — bewusst im selben Browserspeicher wie
/// der Dienst-Browser der App. So liegt die Authentik-Sitzung danach auch dort,
/// und Radarr, Sonarr & Co. öffnen sich ohne zweite Anmeldung. (Der System-
/// Anmeldedialog teilt seine Cookies nur mit Safari, nie mit der App.)
@MainActor
final class AuthenticationCoordinator: NSObject, ObservableObject {
    @Published private(set) var isAuthenticating = false
    private var abschluss: ((Result<String, Error>) -> Void)?

    func start(completion: @escaping (Result<String, Error>) -> Void) {
        guard abschluss == nil else { return }
        guard let oben = Self.obersterController() else {
            completion(.failure(HubAuthenticationError.couldNotStart))
            return
        }
        isAuthenticating = true
        abschluss = completion
        let anmeldung = AnmeldeWebController(start: HubEndpoint.authenticationURL) { [weak self] ergebnis in
            self?.beende(ergebnis)
        }
        let navigation = UINavigationController(rootViewController: anmeldung)
        navigation.presentationController?.delegate = anmeldung
        oben.present(navigation, animated: true)
    }

    private func beende(_ ergebnis: Result<String, Error>) {
        guard let abschluss else { return }
        self.abschluss = nil
        isAuthenticating = false
        abschluss(ergebnis)
    }

    private static func obersterController() -> UIViewController? {
        let szenen = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let fenster = szenen.flatMap(\.windows).first(where: \.isKeyWindow) ?? szenen.flatMap(\.windows).first
        var oben = fenster?.rootViewController
        while let darueber = oben?.presentedViewController { oben = darueber }
        return oben
    }
}

@MainActor
final class AnmeldeWebController: UIViewController, WKNavigationDelegate, UIAdaptivePresentationControllerDelegate {
    private let start: URL
    private var fertig: ((Result<String, Error>) -> Void)?
    private var web: WKWebView?
    private let ladeanzeige = UIProgressView(progressViewStyle: .bar)
    private var beobachtung: NSKeyValueObservation?

    init(start: URL, fertig: @escaping (Result<String, Error>) -> Void) {
        self.start = start
        self.fertig = fertig
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("nicht genutzt") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        title = "Anmelden"
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            systemItem: .cancel,
            primaryAction: UIAction { [weak self] _ in self?.schliesse(.failure(HubAuthenticationError.cancelled)) }
        )

        let einstellung = WKWebViewConfiguration()
        // Derselbe dauerhafte Speicher wie im Dienst-Browser.
        einstellung.websiteDataStore = .default()
        let web = WKWebView(frame: view.bounds, configuration: einstellung)
        web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        web.navigationDelegate = self
        view.addSubview(web)
        self.web = web

        ladeanzeige.frame = CGRect(x: 0, y: view.safeAreaInsets.top, width: view.bounds.width, height: 2)
        ladeanzeige.autoresizingMask = [.flexibleWidth]
        view.addSubview(ladeanzeige)
        let anzeige = ladeanzeige
        beobachtung = web.observe(\.estimatedProgress) { web, _ in
            MainActor.assumeIsolated {
                anzeige.setProgress(Float(web.estimatedProgress), animated: true)
                anzeige.isHidden = web.estimatedProgress >= 1
            }
        }
        web.load(URLRequest(url: start))
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        ladeanzeige.frame.origin.y = view.safeAreaInsets.top
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let adresse = navigationAction.request.url, adresse.scheme?.lowercased() == "gallienhub" else {
            return .allow
        }
        let code = URLComponents(url: adresse, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "code" })?.value
        if let code, !code.isEmpty {
            schliesse(.success(code))
        } else {
            schliesse(.failure(HubAuthenticationError.invalidCallback))
        }
        return .cancel
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let fehler = error as NSError
        // Abgebrochene Ladevorgänge (Weiterleitungen, unser eigener Rücksprung) sind kein Fehler.
        if fehler.domain == NSURLErrorDomain, fehler.code == NSURLErrorCancelled { return }
        if fehler.domain == "WebKitErrorDomain", fehler.code == 102 { return }
        schliesse(.failure(error))
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        melde(.failure(HubAuthenticationError.cancelled))
    }

    private func schliesse(_ ergebnis: Result<String, Error>) {
        guard fertig != nil else { return }
        dismiss(animated: true)
        melde(ergebnis)
    }

    private func melde(_ ergebnis: Result<String, Error>) {
        guard let fertig else { return }
        self.fertig = nil
        beobachtung = nil
        fertig(ergebnis)
    }
}
