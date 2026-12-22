import SwiftUI

enum NoraSupport: CaseIterable, Identifiable {
    case telegram, whatsapp, email
    var id: Self { self }
    var title: String {
        switch self {
        case .telegram: "Telegram"
        case .whatsapp: "WhatsApp"
        case .email: "Email"
        }
    }
    var url: URL {
        switch self {
        case .telegram: URL(string: "https://t.me/noraphillip")!
        case .whatsapp: URL(string: "https://wa.me/2348153329197")!
        case .email: URL(string: "mailto:brightkteam92@gmail.com")!
        }
    }
}

struct AboutView: View {
    var body: some View {
        List {
            Section {
                HStack(spacing: 16) {
                    NoraMark(size: 36)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Nora Flash Sender").font(.headline)
                        Text("Built by Nora").foregroundStyle(NoraColor.muted)
                    }
                }.padding(.vertical, 8)
            }
            Section("Support") {
                ForEach(NoraSupport.allCases) { entry in
                    Link(entry.title, destination: entry.url)
                        .frame(minHeight: 44)
                        .accessibilityLabel("\(entry.title) support")
                }
            }
        }.navigationTitle("About Nora")
    }
}

struct SettingsView: View {
    @ObservedObject var model: SendModel
    @ObservedObject var tron: DeviceTronModel
    @Binding var appearance: String
    @Binding var visualTheme: NoraTheme
    @Binding var showTronWallet: Bool
    @State private var url = ""
    @State private var secret = ""
    @State private var testing = false
    @State private var error: String?
    @State private var clear = false
    @State private var signOut = false

    var body: some View {
        NavigationStack {
            Form {
                if !model.fixture {
                    Section("Wallets") {
                        Button { showTronWallet = true } label: {
                            LabeledContent("TRON Wallet", value: tron.address == nil ? "Import" : "On this iPhone")
                        }
                    }
                }
                Section("Connection") {
                    LabeledContent("Backend", value: model.connected ? "Connected" : "Disconnected")
                    LabeledContent("Transfers", value: model.compatible ? "Backend wallet available" : "Unavailable")
                    if let origin = model.endpoint?.origin.host {
                        LabeledContent("Host", value: origin)
                    }
                    if !model.fixture {
                        TextField("HTTPS backend URL", text: $url).keyboardType(.URL)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        SecureField("Installation credential", text: $secret)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button(testing ? "Testing connection…" : "Test connection and activate") {
                            testing = true
                            error = nil
                            Task {
                                defer { testing = false }
                                do { try await model.connect(url, key: secret); secret = "" }
                                catch { self.error = (error as? TransferError ?? .connection).localizedDescription }
                            }
                        }.disabled(testing || model.busy || model.unresolved != nil || url.isEmpty || secret.isEmpty)
                    }
                    if let error { Text(error).foregroundStyle(NoraColor.muted) }
                    Button("Refresh asset catalog") { Task { await model.refresh(force: true) } }
                }
                Section("Appearance") {
                    ForEach(NoraTheme.allCases) { theme in
                        Button {
                            visualTheme = theme
                        } label: {
                            HStack(spacing: 14) {
                                ThemeThumbnail(theme: theme)
                                Text(theme.name).foregroundStyle(NoraColor.text)
                                Spacer()
                                if theme == visualTheme {
                                    Image(systemName: "checkmark.circle.fill").accessibilityHidden(true)
                                }
                            }
                        }
                        .accessibilityIdentifier("theme-" + theme.rawValue)
                        .accessibilityAddTraits(theme == visualTheme ? [.isSelected] : [])
                    }
                    Picker("Settings and History appearance", selection: $appearance) {
                        Text("Dark").tag("dark")
                        Text("Light").tag("light")
                        Text("System").tag("system")
                    }
                }
                Section("Privacy") {
                    Text("The TRON wallet is held on this iPhone. Other supported wallets are held by the connected backend.")
                    Button("Clear saved recipients", role: .destructive) { clear = true }
                    Button("Sign out", role: .destructive) { signOut = true }
                        .disabled(model.endpoint == nil || model.busy || model.unresolved != nil)
                }
                Section("Support") {
                    NavigationLink("About Nora") { AboutView() }
                }
            }
            .navigationTitle("Settings")
            .navigationDestination(isPresented: $showTronWallet) {
                TronWalletSettings(model: tron)
            }
            .confirmationDialog("Clear saved recipients?", isPresented: $clear, titleVisibility: .visible) {
                Button("Clear saved recipients", role: .destructive) { model.clearRecipients() }
            }
            .confirmationDialog("Sign out of this installation?", isPresented: $signOut, titleVisibility: .visible) {
                Button("Sign out", role: .destructive) { model.disconnect(); secret = ""; url = "" }
            }
        }
    }
}
