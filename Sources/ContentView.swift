import SwiftUI

struct ContentView: View {
    @StateObject private var app = AppState()
    @StateObject private var updater = AppUpdater()
    @ObservedObject private var special = SpecialTheme.shared
    @State private var booting = true
    @State private var showTailscaleWarning = false
    @State private var tailscaleWarningDismissedThisActivation = false
    @State private var tailscaleCheckTask: Task<Void, Never>?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            Group {
                if !app.connected {
                    ServerSetupView()
                } else if app.profile == nil {
                    ProfilePickerView()
                } else {
                    // Beginnt oder endet ein Sonderdesign, baut sich die Oberfläche mit dessen Farben neu auf
                    MainView().id(special.id)
                }
            }
            if showTailscaleWarning, !booting {
                TailscaleWarningBanner {
                    tailscaleWarningDismissedThisActivation = true
                    withAnimation(.snappy(duration: 0.18)) { showTailscaleWarning = false }
                }
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .transition(.move(edge: .top).combined(with: .opacity))
                .zIndex(8)
            }
            if booting { SplashView().transition(.opacity).zIndex(10) }
            if app.connected, app.profile != nil { LaufBehaltenHost() }
        }
        .scrollDismissesKeyboard(.interactively)
        .environmentObject(app)
        .environmentObject(app.player)
        .environmentObject(app.player.nowState)
        .environment(\.playerRef, app.player)
        .environmentObject(app.downloads)
        .environmentObject(app.player.clock)
        .environmentObject(app.sync)
        .environment(\.liquidGlass, app.liquidGlass)
        .task {
            DiscoverServices.app = app   // fuer Siri/Kurzbefehle
            await app.restore()
            if let t = PendingPlay.track {   // per Siri kalt gestartet
                app.player.play(tracks: [t], contextName: "Siri", contextURI: "")
                PendingPlay.track = nil
            }
            try? await Task.sleep(nanoseconds: 500_000_000)   // kurze Mindestanzeige
            withAnimation(.easeOut(duration: 0.4)) { booting = false }
            SpecialTheme.shared.appAktiv()   // Fenster für die Ausbrüche beim Tippen (braucht die Szene)
            await checkGallienReachability()
            // Nach dem Start pruefen, ob eine neuere signierte Version bereitsteht.
            AppUpdater.beforeExit = { app.player.prepareForExit() }
            if app.connected { await updater.check(api: app.api) }
        }
        .onChange(of: scenePhase) { phase in
            // Bei jedem Entsperren / Zurueck-in-den-Vordergrund erneut pruefen.
            // check() oeffnet bei einem neuen Build direkt Apples Installations-
            // Dialog (kein eigener Zwischen-Dialog mehr), pro Build nur einmal.
            if phase == .active, !booting {
                // App-Logo: abgelehnten Wechsel nachholen, am PC geänderte Wahl übernehmen
                AppLogo.nachholen()
                if app.connected { Task { await app.syncAppLogo() } }
                SpecialTheme.shared.appAktiv()   // Vorspann beim Zurückkehren, Tippen-Fenster
                tailscaleWarningDismissedThisActivation = false
                Task { await checkGallienReachability() }
                if app.connected { Task { await updater.check(api: app.api) } }
            } else if phase != .active {
                tailscaleCheckTask?.cancel()
                tailscaleCheckTask = nil
                tailscaleWarningDismissedThisActivation = false
                withAnimation(.snappy(duration: 0.16)) { showTailscaleWarning = false }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func checkGallienReachability() async {
        tailscaleCheckTask?.cancel()
        let task = Task { @MainActor in
            guard !booting, !tailscaleWarningDismissedThisActivation else { return }
            let reachable = await app.api.ping()
            guard !Task.isCancelled else { return }
            if reachable {
                withAnimation(.snappy(duration: 0.18)) { showTailscaleWarning = false }
            } else if !tailscaleWarningDismissedThisActivation {
                withAnimation(.snappy(duration: 0.22)) { showTailscaleWarning = true }
            }
        }
        tailscaleCheckTask = task
        await task.value
    }
}


struct TailscaleWarningBanner: View {
    let close: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 19, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)

            VStack(alignment: .leading, spacing: 2) {
                Text("Server nicht erreichbar")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                Text("Discover erreicht den Server gerade nicht. Wenn du unterwegs bist, Tailscale einschalten.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.92))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(.white.opacity(0.20), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Hinweis schliessen")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(hex6: 0xD32F2F))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - Ladescreen
struct SplashView: View {
    @State private var pulse = false
    var body: some View {
        ZStack {
            Color(hex6: 0x121212).ignoresSafeArea()
            VStack(spacing: 16) {
                Image(AppLogo.imageName(AppLogo.current))
                    .resizable().scaledToFit()
                    .frame(width: 84, height: 84)              // Logo ohne Hintergrund, keine Kachel
                    .scaleEffect(pulse ? 1.06 : 0.92)
                Text("Lädt…").font(.system(size: 13)).foregroundStyle(.white.opacity(0.55))
            }
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 0.75).repeatForever(autoreverses: true)) { pulse = true }
        }
    }
}

// MARK: - Server-Adresse
struct ServerSetupView: View {
    @EnvironmentObject var app: AppState
    @State private var input = ""
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        VStack(spacing: 22) {
            Spacer()
            Image(systemName: "waveform.circle.fill")
                .font(.system(size: 64)).foregroundStyle(.green)
            Text("Discover").font(.largeTitle.bold())
            Text("Server-Adresse eingeben (LAN oder Tailscale)")
                .font(.subheadline).foregroundStyle(.secondary)
            TextField("z.B. 192.168.2.14:5555", text: $input)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .padding().background(.ultraThinMaterial)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal)
            if let error { Text(error).font(.footnote).foregroundStyle(.red) }
            Button {
                Task {
                    busy = true; error = nil
                    error = await app.connect(server: input)
                    busy = false
                }
            } label: {
                Text(busy ? "Verbinde…" : "Verbinden")
                    .frame(maxWidth: .infinity).padding()
                    .background(.green).foregroundStyle(.black)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .disabled(input.isEmpty || busy)
            .padding(.horizontal)
            Spacer()
            Text(AppInfo.version).font(.caption2).foregroundStyle(.secondary).padding(.bottom, 8)
        }
        .onAppear { if input.isEmpty { input = app.serverURL } }
    }
}

// MARK: - Profil-Auswahl
struct ProfilePickerView: View {
    @EnvironmentObject var app: AppState
    @State private var profiles: [Profile] = []
    @State private var error: String?

    var body: some View {
        VStack(spacing: 24) {
            Text("Profil wählen").font(.title2.bold()).padding(.top, 40)
            if let error { Text(error).foregroundStyle(.red) }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120))], spacing: 20) {
                    ForEach(profiles) { p in
                        Button { app.selectProfile(p) } label: {
                            VStack(spacing: 10) {
                                Circle()
                                    .fill(LinearGradient(colors: avatarGradient(p.color),
                                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                                    .frame(width: 84, height: 84)
                                    .overlay(Text(String(p.name.prefix(1)))
                                        .font(.largeTitle.bold()).foregroundStyle(.white))
                                Text(p.name).font(.headline)
                            }
                        }.buttonStyle(.plain)
                    }
                }.padding()
            }
            Button("Anderer Server") { app.connected = false }
                .font(.footnote).foregroundStyle(.secondary)
            Spacer()
            Text("\(app.serverURL) · \(AppInfo.version)")
                .font(.caption2).foregroundStyle(.secondary)
                .lineLimit(1).padding(.horizontal).padding(.bottom, 8)
        }
        .task {
            do { profiles = try await app.api.profiles() }
            catch { self.error = error.localizedDescription }
        }
    }
}

// MARK: - Helpers
extension Color {
    init?(hex: String?) {
        guard var h = hex else { return nil }
        h = h.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard h.count == 6, let v = UInt64(h, radix: 16) else { return nil }
        self = Color(red: Double((v >> 16) & 0xff)/255,
                     green: Double((v >> 8) & 0xff)/255,
                     blue: Double(v & 0xff)/255)
    }
}
