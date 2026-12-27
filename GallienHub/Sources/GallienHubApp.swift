import AuthenticationServices
import CoreSpotlight
import SwiftUI

@main
struct GallienHubApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var hub: HubStore
    @State private var updater = HubAppUpdater()
    @Environment(\.scenePhase) private var phase

    init() {
        HubNotificationCoordinator.shared.configure()
        Absturzberichte.shared.starten()
        let argumente = ProcessInfo.processInfo.arguments
        _hub = State(initialValue: HubStore(demo: argumente.contains("-demo")))
        #if DEBUG
        Schaukasten.hoereAufRollen()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            Wurzel()
                .environment(hub)
                .preferredColorScheme(.dark)
                .tint(.white)
                .toggleStyle(AppleSchalter())
                // Große Schrift ja, aber nur so groß, dass Kacheln lesbar bleiben.
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .task { await hub.starte() }
                .task { await hub.verfolgeDownloads() }
                .onOpenURL { hub.oeffne(link: $0) }
                .onContinueUserActivity(CSSearchableItemActionType) { aktivitaet in
                    if let link = Spotlight.link(fuer: aktivitaet) { hub.oeffne(link: link) }
                }
                .onAppear { Schnellaktion.verbinden { hub.oeffne(link: $0) } }
                .onChange(of: phase) { _, neu in
                    guard !hub.demo else { return }
                    if neu == .background {
                        HubNotificationCoordinator.shared.scheduleBackgroundRefresh()
                    } else if neu == .active {
                        Task {
                            await updater.checkForUpdate()
                            if hub.anmeldung == .bereit { await hub.allesLaden() }
                        }
                    }
                }
                .onAppear {
                    HubNotificationCoordinator.shared.openControlHandler = {
                        hub.bereich = .start
                        hub.zentraleOffen = true
                    }
                }
        }
    }
}

/// Entscheidet zwischen Anmeldung und App.
struct Wurzel: View {
    @Environment(HubStore.self) private var hub
    /// Das Startbild darf einmal ausspielen, auch wenn der Server schneller ist.
    @State private var startbildDurch = false

    private var zeigeStartbild: Bool { hub.anmeldung == .pruefe || !startbildDurch }

    var body: some View {
        ZStack {
            switch hub.anmeldung {
            case .pruefe:
                HubHintergrund()
            case .abgemeldet:
                AnmeldeAnsicht()
                    .transition(.opacity)
            case .bereit:
                #if DEBUG
                if hub.demo, let seite = Schaukasten.gewuenscht {
                    Schaukasten(seite: seite)
                } else {
                    HauptAnsicht().transition(.opacity)
                }
                #else
                HauptAnsicht()
                    .transition(.opacity)
                #endif
            }
            if zeigeStartbild {
                StartBild()
                    .transition(.asymmetric(insertion: .identity,
                                            removal: .opacity.combined(with: .scale(scale: 1.25))))
                    .zIndex(1)
            }
            if let seit = hub.neustartSeit, !hub.neustartVerdeckt {
                NeustartAnzeige(seit: seit)
                    .transition(.opacity)
            }
            HinweisLeiste()
        }
        .animation(.smooth(duration: 0.35), value: hub.anmeldung)
        .animation(.smooth(duration: 0.3), value: hub.neustartSeit)
        .animation(.smooth(duration: 0.5), value: zeigeStartbild)
        .task {
            try? await Task.sleep(for: .seconds(1.1))
            startbildDurch = true
        }
    }
}

struct AnmeldeAnsicht: View {
    @Environment(HubStore.self) private var hub
    @StateObject private var anmeldung = AuthenticationCoordinator()

    var body: some View {
        ZStack {
            HubHintergrund()
            VStack(spacing: 22) {
                Spacer()
                GallienLogo(groesse: 112)
                VStack(spacing: 8) {
                    Text("Gallien Hub")
                        .font(.largeTitle.weight(.bold))
                    Text("Deine Serverzentrale – Dienste, Medien und Hardware an einem Ort.")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                }
                Spacer()
                if let fehler = hub.anmeldeFehler {
                    Label(fehler, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(HubFarbe.bernstein)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                }
                Button {
                    anmeldung.start { ergebnis in
                        switch ergebnis {
                        case .success(let code):
                            Task { await hub.anmeldenMitCode(code) }
                        case .failure(let fehler):
                            let abgebrochen = (fehler as? HubAuthenticationError) == .cancelled
                            if !abgebrochen { hub.anmeldeFehler = fehler.localizedDescription }
                        }
                    }
                } label: {
                    Group {
                        if anmeldung.isAuthenticating {
                            ProgressView().tint(.black)
                        } else {
                            Label("Mit Authentik anmelden", systemImage: "person.badge.key.fill")
                        }
                    }
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.glassProminent)
                .tint(.white)
                .foregroundStyle(.black)
                .controlSize(.large)
                .padding(.horizontal, 28)
                .disabled(anmeldung.isAuthenticating)
                Text("Über Tailscale – oder zu Hause direkt im WLAN.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(.bottom, 12)
            }
        }
    }
}

/// Die vier Bereiche plus Suche — Apples eigene Tab-Leiste aus Glas.
struct HauptAnsicht: View {
    @Environment(HubStore.self) private var hub

    var body: some View {
        @Bindable var hub = hub
        TabView(selection: $hub.bereich) {
            Tab("Start", systemImage: "house.fill", value: Bereich.start) {
                StartAnsicht()
            }
            .badge(hub.ungesehen.count)

            Tab("Medien", systemImage: "film.stack", value: Bereich.medien) {
                MedienAnsicht()
            }
            .badge(hub.medienProbleme)

            Tab("Dienste", systemImage: "square.grid.2x2.fill", value: Bereich.dienste) {
                DiensteAnsicht()
            }

            Tab("Server", systemImage: "server.rack", value: Bereich.server) {
                ServerAnsicht()
            }

            Tab("Suche", systemImage: "magnifyingglass", value: Bereich.suche, role: .search) {
                SuchAnsicht()
            }
        }
        // iPad: Leiste oben, auf Wunsch als Seitenleiste. iPhone unverändert.
        .tabViewStyle(.sidebarAdaptable)
        .tabBarMinimizeBehavior(.onScrollDown)
        .fullScreenCover(item: $hub.offenerDienst) { DienstBrowser(dienst: $0) }
        .alert("Server neu starten?", isPresented: $hub.neustartFragen) {
            Button("Neu starten", role: .destructive) {
                Task { await hub.neustartAusloesen() }
            }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text(hub.neustartText)
        }
        .task {
            guard !hub.demo else { return }
            HubNotificationCoordinator.shared.requestAuthorizationIfNeeded()
            HubNotificationCoordinator.shared.scheduleBackgroundRefresh()
        }
    }
}
