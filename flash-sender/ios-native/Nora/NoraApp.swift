import SwiftUI

@main
struct NoraApp: App {
    @StateObject private var model = SendModel()
    @StateObject private var tron = DeviceTronModel()
    @AppStorage("nora.send.usesTRON") private var usingTron = true
    @AppStorage("nora.visualTheme") private var visualTheme: NoraTheme = .lagoon
    @State private var showTronSettings = false
    @AppStorage("nora.standalone.appearance") private var appearance = "light"
    @AppStorage("nora.welcomed") private var welcomed = false
    @Environment(\.scenePhase) private var scene
    @State private var tab = 0
    @State private var fixtureWelcomed = false

    private var hasWelcomed: Bool {
        #if DEBUG
        if tron.fixture { return true }
        if model.fixture {
            return fixtureWelcomed || !ProcessInfo.processInfo.arguments.contains("--nora-welcome")
        }
        #endif
        return welcomed
    }

    private var theme: ColorScheme? {
        let arguments = ProcessInfo.processInfo.arguments
        #if DEBUG
        if tron.fixture { return visualTheme.scheme }
        if arguments.contains("--nora-light") { return .light }
        if arguments.contains("--nora-fixture") { return .dark }
        #endif
        if tab == 0 { return visualTheme.scheme }
        return appearance == "system" ? nil : appearance == "light" ? .light : .dark
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if hasWelcomed {
                    VStack(spacing: 0) {
                        if model.fixture && !tron.fixture {
                            EnvironmentBadge(text: "FIXTURE · NO FUNDS").padding(.vertical, 4)
                        }
                        TabView(selection: $tab) {
                            if model.fixture && !tron.fixture {
                                SendView(model: model) { tab = 1 }.tag(0)
                                    .tabItem { Label("Send", systemImage: "arrow.up.right") }
                            } else {
                                UnifiedSendView(
                                    backend: model, tron: tron, usingTron: $usingTron,
                                    openHistory: { tab = 1 },
                                    openSettings: { tab = 2 },
                                    openConnection: { showTronSettings = false; tab = 2 },
                                    openWallet: { showTronSettings = true; tab = 2 }
                                )
                                .toolbar(.hidden, for: .tabBar)
                                .tag(0).tabItem { Label("Send", systemImage: "paperplane.fill") }
                            }
                            HistoryView(model: model, tron: tron) {
                                if !model.fixture { usingTron = false }
                                tab = 0
                            }
                            .tag(1).tabItem { Label("History", systemImage: "clock") }
                            SettingsView(model: model, tron: tron, appearance: $appearance, visualTheme: $visualTheme, showTronWallet: $showTronSettings)
                                .tag(2).tabItem { Label("Settings", systemImage: "gearshape") }
                        }
                    }.background(NoraColor.canvas)
                } else {
                    WelcomeView(fixture: model.fixture) {
                        if model.fixture { fixtureWelcomed = true }
                        else { welcomed = true }
                    }
                }
            }
            .environment(\.noraTheme, visualTheme)
            .foregroundStyle(NoraColor.text)
            .preferredColorScheme(theme)
            .tint(NoraColor.action)
            .task(id: scene) { if scene == .active { await model.refresh() } }
            #if DEBUG
            .task {
                if tron.fixture {
                    usingTron = true
                    if let flag = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix("--nora-theme=") }),
                       let selected = NoraTheme(rawValue: String(flag.dropFirst("--nora-theme=".count))) {
                        visualTheme = selected
                    }
                    if ProcessInfo.processInfo.arguments.contains("--nora-theme-review") {
                        await tron.review()
                    }
                }
            }
            #endif
            .task(id: scene == .active ? model.unresolved : nil) { if scene == .active { await model.poll() } }
        }
    }
}

struct WelcomeView: View {
    let fixture: Bool
    let start: () -> Void
    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            if fixture { EnvironmentBadge(text: "FIXTURE · NO FUNDS") }
            NoraMark().scaleEffect(pulse ? 1.12 : 1)
            Text("Nora").font(.largeTitle.weight(.semibold))
            Text("By Nora’s Tech").foregroundStyle(NoraColor.muted)
            Spacer()
            Button("Continue to Send", action: start).buttonStyle(NoraButton())
        }
        .frame(maxWidth: 420).padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(NoraColor.canvas.ignoresSafeArea())
        .task {
            guard !reduceMotion else { return }
            withAnimation(.easeOut(duration: 0.17)) { pulse = true }
            try? await Task.sleep(for: .milliseconds(170))
            withAnimation(.easeIn(duration: 0.17)) { pulse = false }
        }
    }
}

#if DEBUG
#Preview("Welcome") {
    WelcomeView(fixture: true, start: {}).preferredColorScheme(.dark)
}
#Preview("About Nora") {
    NavigationStack { AboutView() }.preferredColorScheme(.light)
}
#endif
