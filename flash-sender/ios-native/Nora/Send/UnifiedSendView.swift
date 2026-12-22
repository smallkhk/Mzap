import SwiftUI
import UIKit

struct UnifiedSendView: View {
    @ObservedObject var backend: SendModel
    @ObservedObject var tron: DeviceTronModel
    @Binding var usingTron: Bool
    let openHistory: () -> Void
    let openSettings: () -> Void
    let openConnection: () -> Void
    let openWallet: () -> Void
    @Environment(\.noraTheme) private var theme
    @Environment(\.locale) private var locale
    @State private var picker = false
    @State private var scan = false
    @State private var search = ""
    @State private var saveRecipient = false
    @State private var recipientLabel = ""
    @FocusState private var amountFocused: Bool
    @FocusState private var recipientFocused: Bool
    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledMetric(relativeTo: .largeTitle) private var amountSize = 58

    private var amount: Binding<String> {
        let draft = usingTron ? $tron.amount : $backend.amount
        let separator = locale.decimalSeparator ?? "."
        return Binding(get: { draft.wrappedValue }, set: { draft.wrappedValue = $0.replacingOccurrences(of: separator, with: ".") })
    }
    private var recipient: Binding<String> { usingTron ? $tron.recipient : $backend.recipient }
    private var symbol: String { usingTron ? tron.asset.label : backend.selected?.symbol ?? "Choose asset" }
    private var network: String {
        if usingTron { return "TRON Mainnet" }
        guard let chain = backend.selected?.network else { return "Backend" }
        return "\(chain.name) · \(chain.environment)"
    }
    private var summary: String? {
        if usingTron { return tron.balance.map { "Available \($0) \(tron.asset.label)" } }
        return backend.wallet?.asset.map { "Available \($0.formatted) \($0.symbol)" }
    }
    private var busy: Bool { usingTron ? tron.busy : backend.busy }
    private var unresolved: Bool { usingTron ? tron.unacknowledged != nil : backend.unresolved != nil }
    private var ready: Bool { usingTron ? tron.canReview : backend.canReview }
    private var notice: String? { usingTron ? tron.issue : backend.notice }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 6) {
                    heading
                    themedAmount
                    if theme.isKeypad {
                        VStack(spacing: 5) { recipientPanel; keypad }
                            .padding(.vertical, 3)
                            .background(theme.surface, in: RoundedRectangle(cornerRadius: 22))
                    } else {
                        recipientPanel
                    }
                    if usingTron && tron.unacknowledged == nil && tron.pending != nil {
                        Button("Transfer submitted · View history", systemImage: "clock", action: openHistory)
                            .font(.footnote.weight(.semibold)).frame(minHeight: 44)
                    }
                    if let notice {
                        Label(notice, systemImage: "exclamationmark.circle")
                            .font(.footnote).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .frame(maxWidth: 460)
                .padding(.horizontal, 20).padding(.vertical, 5).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background { ThemeBackground(theme: theme) }
            .foregroundStyle(theme.ink)
            .tint(theme == .circuit ? theme.ink : theme.accent)
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 10) {
                    sendAction
                    if theme == .circuit { circuitTabs }
                }
                .background(theme.canvas)
            }
            .task(id: (tron.address ?? "") + "/" + tron.asset.id) { await tron.refresh() }
            .sheet(isPresented: $picker) { assetPicker }
            .sheet(isPresented: $scan) { scanner }
            .fullScreenCover(item: $tron.quote) { quote in
                FlightReview(
                    amount: "\(quote.display) \(quote.asset.label)", from: quote.sender, to: quote.recipient,
                    network: "TRON Mainnet",
                    contract: quote.asset.contract, feeLabel: "Fee reserve",
                    fee: "\(ExactAmount.display(String(quote.reserve), decimals: 6) ?? "—") TRX",
                    total: tronTotal(quote), expected: quote.estimatedBurn.flatMap { ExactAmount.display(String($0), decimals: 6) }.map { $0 + " TRX" }, networkCap: quote.energyCap > 0 ? (ExactAmount.display(String(quote.energyCap), decimals: 6).map { $0 + " TRX" }) : nil, isTron: true, notes: ["This sends real assets from the wallet on this iPhone."],
                    buttonTitle: "Send on Mainnet", requiresAcknowledgment: false, busy: tron.busy
                ) {
                    await tron.send(quote)
                    if tron.pending != nil { await tron.refresh() }
                }
            }
            .fullScreenCover(item: $backend.quote) { quote in
                FlightReview(
                    amount: "\(quote.amountDisplay) \(quote.symbol)", from: quote.from, to: quote.to,
                    network: "\(quote.network.name) · \(quote.network.environment)",
                    contract: quote.contractAddress, feeLabel: "Estimated network fee",
                    fee: "\(quote.estimatedFeeDisplay) \(quote.nativeSymbol)",
                    total: nil, expected: nil, networkCap: nil, isTron: false, notes: quote.warnings,
                    buttonTitle: quote.network.isTestnet ? "Confirm and send" : "Send on Mainnet",
                    requiresAcknowledgment: !quote.network.isTestnet, busy: backend.busy
                ) {
                    await backend.send(quote)
                    if backend.unresolved != nil || backend.records.contains(where: { $0.clientRef == quote.id }) { openHistory() }
                }
            }
            .alert("Save recipient", isPresented: $saveRecipient) {
                TextField("Recipient label", text: $recipientLabel)
                Button("Save") { backend.remember(recipientLabel) }
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { wordmark; Spacer(minLength: 8); networkBadge }
                VStack(alignment: .leading, spacing: 8) { wordmark; networkBadge }
            }
            HStack {
                Text("Send").font(theme.type(theme.titleSize, theme == .circuit ? .black : .bold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if theme == .circuit { ThemeArtwork(kind: .sticker).frame(width: 120, height: 85) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var wordmark: some View {
        Menu {
            Button("History", systemImage: "clock", action: openHistory)
            Button("Settings", systemImage: "gearshape", action: openSettings)
        } label: {
            HStack(spacing: 8) {
                ThemeMark(theme: theme).frame(width: 43, height: 31)
                Text("Nora").font(theme.type(27))
            }.frame(minHeight: 44)
        }.accessibilityLabel("Nora navigation")
    }

    private var networkBadge: some View {
        Button {
            search = ""
            picker = true
        } label: {
            HStack {
                networkIcon.frame(width: 22, height: 22)
                Text(network).font(.subheadline.weight(.semibold))
            }.padding(.horizontal, 12).frame(minHeight: 44)
                .modifier(ThemePlate(theme: theme, fill: theme.surface, radius: theme == .circuit ? 13 : 22))
        }.buttonStyle(ThemePress(theme: theme))
    }

    @ViewBuilder private var networkIcon: some View {
        if usingTron { TronGlyph().stroke(Color(noraHex: 0xEF1427), lineWidth: 1.8) }
        else { Image(systemName: "network") }
    }

    @ViewBuilder private var themedAmount: some View {
        switch theme {
        case .lagoon:
            ThemeArtwork(kind: .lagoon(review: false)).frame(height: 132).padding(.top, -17)
                .overlay(alignment: .topTrailing) { if tron.fixture { fixtureMark } }
            assetButton.frame(maxWidth: 245)
            amountEntry
        case .ember:
            ZStack {
                ThemeArtwork(kind: .dial)
                VStack(spacing: 4) {
                    assetButton.frame(maxWidth: 165)
                    amountEntry.padding(.horizontal, 56)
                }
            }.frame(height: 288).padding(.top, -22)
                .overlay(alignment: .topTrailing) { if tron.fixture { fixtureMark } }
        case .circuit:
            assetButton
            amountEntry.padding(.horizontal, 15).frame(minHeight: 151)
                .modifier(ThemePlate(theme: theme, fill: theme.accent))
            shortcuts.padding(.vertical, 10)
        }
    }

    private var assetButton: some View {
        Button {
            amountFocused = false
            search = ""
            picker = true
        } label: {
            HStack(spacing: 12) {
                networkIcon.frame(width: 27, height: 27)
                Text(symbol).font(theme.type(theme == .circuit ? 28 : 21)).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: theme == .ember ? 4 : 12)
                Image(systemName: "chevron.down").font(.subheadline.weight(.semibold))
            }
            .padding(.horizontal, theme == .ember ? 12 : 20).padding(.vertical, 8)
            .frame(minHeight: theme == .ember ? 44 : 49)
            .modifier(ThemePlate(theme: theme, fill: theme.surface, radius: theme == .circuit ? 15 : 24))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Asset, \(symbol)")
    }

    private var fixtureMark: some View {
        Text("FIXTURE · NO FUNDS").font(.system(size: 8, weight: .semibold))
            .foregroundStyle(theme.muted).padding(3).accessibilityHidden(true)
    }

    private var amountEntry: some View {
        VStack(alignment: theme == .circuit ? .leading : .center, spacing: 0) {
            Group {
                if theme.isKeypad {
                    Text(amount.wrappedValue.isEmpty ? "0.00" : amount.wrappedValue)
                        .accessibilityIdentifier("theme-amount")
                } else {
                    TextField("0.00", text: amount)
                        .focused($amountFocused).keyboardType(.decimalPad)
                        .accessibilityIdentifier("theme-amount")
                }
            }.font(theme.type(amountSize * theme.amountSize / 58, theme == .circuit ? .black : .bold, numbers: true))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
                .frame(maxWidth: .infinity, alignment: theme == .circuit ? .leading : .center)
                .accessibilityLabel("Amount")
                .accessibilityValue(amount.wrappedValue)
            if let summary {
                Text(theme == .ember ? summary.uppercased() : summary)
                    .font(theme.type(theme == .ember ? 15 : 17, theme == .circuit ? .bold : .medium))
                    .foregroundStyle(theme == .circuit ? theme.ink : theme.muted)
                    .multilineTextAlignment(.center).lineLimit(2)
            } else {
                Text(usingTron && tron.address == nil ? "Import a TRON wallet in Settings." : "Balance unavailable")
                    .font(.subheadline).foregroundStyle(theme.muted)
            }
        }.padding(.vertical, theme == .circuit ? 10 : 2)
    }

    private var decimals: Int { usingTron ? tron.asset.decimals : backend.selected?.decimals ?? 0 }

    private var keypad: some View {
        let separator = locale.decimalSeparator ?? "."
        let keys = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "delete", "0", separator]
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 6) {
            ForEach(keys, id: \.self) { key in
                Button {
                    if key == "delete" { amount.wrappedValue = String(amount.wrappedValue.dropLast()); return }
                    let digit = key == separator ? "." : key
                    let current = amount.wrappedValue
                    if digit == "." {
                        guard decimals > 0, !current.contains(".") else { return }
                        amount.wrappedValue = current.isEmpty ? "0." : current + "."
                    } else if current.count < 80 {
                        if let dot = current.firstIndex(of: "."), current.distance(from: dot, to: current.endIndex) > decimals { return }
                        amount.wrappedValue = current == "0" ? digit : current + digit
                    }
                } label: {
                    Group {
                        if key == "delete" { Image(systemName: "delete.left") }
                        else { Text(key) }
                    }.font(theme.type(25, .medium, numbers: true))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .modifier(ThemePlate(theme: theme, fill: theme.key, radius: theme == .ember ? 10 : 13))
                }
                .buttonStyle(ThemePress(theme: theme))
                .accessibilityLabel(key == "delete" ? "Delete digit" : key == separator ? "Decimal separator" : key)
                .accessibilityIdentifier("key-" + (key == separator ? "decimal" : key))
            }
        }
        .padding(.horizontal, 2)
        .disabled(busy)
    }

    private var shortcuts: some View {
        HStack(spacing: 8) {
            ForEach([25, 50, 75, 100], id: \.self) { percentage in
                Button(percentage == 100 ? "Max" : "\(percentage)%") {
                    if percentage == 100 && usingTron {
                        Task { await tron.useMaximum() }
                    } else if percentage == 100, let max = backend.tokenMax {
                        amount.wrappedValue = max
                    } else if percentage < 100,
                              let balance = usingTron ? tron.balance : backend.wallet?.asset?.formatted,
                              let raw = ExactAmount.baseUnits(balance, decimals: decimals) {
                        let quarters = percentage / 25
                        var carry = 0
                        let scaled = raw.reversed().map { digit -> Int in
                            let part = (digit.wholeNumberValue ?? 0) * quarters + carry
                            carry = part / 10
                            return part % 10
                        }
                        let digits = (carry > 0 ? [carry] : []) + Array(scaled.reversed())
                        var remainder = 0
                        let units = digits.map { digit -> String in
                            let value = remainder * 10 + digit
                            remainder = value % 4
                            return String(value / 4)
                        }.joined().drop(while: { $0 == "0" })
                        if let display = ExactAmount.display(units.isEmpty ? "0" : String(units), decimals: decimals) {
                            amount.wrappedValue = display
                        }
                    }
                }.font(theme.type(17, .heavy))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .modifier(ThemePlate(theme: theme, fill: theme.surface, radius: 12))
                    .buttonStyle(ThemePress(theme: theme))
                    .disabled(busy || (percentage == 100 && (usingTron ? tron.balance == nil : backend.tokenMax == nil)))
            }
        }
    }

    private var circuitTabs: some View {
        HStack(spacing: 3) {
            circuitTab("Send", "paperplane.fill", selected: true) {}
            circuitTab("Backend", "square.3.layers.3d", action: openConnection)
            circuitTab("History", "clock", action: openHistory)
            circuitTab("Settings", "gearshape", action: openSettings)
        }
        .padding(5).modifier(ThemePlate(theme: theme, fill: theme.surface, radius: 20))
        .frame(maxWidth: 460).padding(.horizontal, 20).padding(.bottom, 6)
    }

    private func circuitTab(_ title: String, _ icon: String, selected: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 20))
                Text(title).font(.caption2.bold())
            }.frame(maxWidth: .infinity, minHeight: 49)
                .background(selected ? theme.accent : .clear, in: RoundedRectangle(cornerRadius: 12))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private var recipientPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            if theme == .lagoon {
                Capsule().fill(theme.border).frame(width: 46, height: 5)
                    .frame(maxWidth: .infinity).accessibilityHidden(true)
            }
            if theme == .circuit && !textSize.isAccessibilitySize {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Recipient").font(theme.type(15))
                        recipientField
                    }
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
                    .modifier(ThemePlate(theme: theme, fill: theme.surface, radius: 12))
                    Button {
                        if let value = UIPasteboard.general.string { fill(value) }
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: "document.on.clipboard")
                            Text("Paste").font(.caption.bold())
                        }.frame(width: 57, height: 64)
                            .modifier(ThemePlate(theme: theme, fill: theme.surface, radius: 12))
                    }.buttonStyle(ThemePress(theme: theme))
                    Button { scan = true } label: {
                        Image(systemName: "viewfinder").font(.title2)
                            .frame(width: 49, height: 64)
                            .modifier(ThemePlate(theme: theme, fill: theme.surface, radius: 12))
                    }.buttonStyle(ThemePress(theme: theme)).accessibilityLabel("Scan recipient")
                }
            } else {
                Text(theme == .ember ? "RECIPIENT" : "Recipient").font(theme.type(16))
                Group {
                    if textSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 4) { recipientField; recipientActions }
                    } else {
                        HStack(spacing: 7) {
                            recipientField.frame(maxWidth: .infinity)
                            Divider().frame(height: 24)
                            recipientActions.fixedSize(horizontal: true, vertical: false)
                        }
                    }
                }.padding(.horizontal, 10)
                    .modifier(ThemePlate(theme: theme, fill: theme.key, radius: 16))
            }
            if !usingTron {
                HStack(spacing: 16) {
                    if !backend.includedRecipients.isEmpty {
                        Menu("Saved recipients") {
                            ForEach(backend.includedRecipients) { entry in
                                Button(entry.label) { backend.recipient = entry.address }
                            }
                        }
                    }
                    if backend.selected?.network.accepts(backend.trimmedRecipient) == true {
                        Button("Save recipient") {
                            recipientLabel = ""
                            saveRecipient = true
                        }
                    }
                }.font(.subheadline)
                if let max = backend.tokenMax {
                    Button("Use maximum amount") { backend.amount = max }.frame(minHeight: 44)
                }
            }
        }
        .padding(theme == .circuit ? 3 : 7)
        .background {
            if theme != .circuit {
                Color.clear.modifier(ThemePlate(theme: theme, fill: theme.surface, outlined: theme == .ember))
            }
        }
    }

    private var recipientField: some View {
        let full = recipient.wrappedValue
        let abbreviated = tron.fixture && usingTron && full == tron.recipient ? "TQ7f…9M2k"
            : full.count > 19 ? String(full.prefix(7)) + "…" + String(full.suffix(6)) : full
        return TextField("Wallet address", text: recipient)
            .focused($recipientFocused)
            .font(theme.type(theme == .circuit ? 19 : 17, .semibold))
            .foregroundStyle(!recipientFocused && !full.isEmpty ? Color.clear : theme.ink)
            .overlay(alignment: .leading) {
                if !recipientFocused && !full.isEmpty {
                    Text(abbreviated).font(theme.type(theme == .circuit ? 19 : 17, .semibold))
                        .lineLimit(1).minimumScaleFactor(0.75).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .frame(minHeight: 44).accessibilityLabel("Recipient address").accessibilityValue(full)
    }

    private var recipientActions: some View {
        HStack(spacing: 4) {
            Button("Paste", systemImage: "document.on.clipboard") {
                if let value = UIPasteboard.general.string { fill(value) }
            }.frame(minHeight: 44)
            Button { scan = true } label: {
                Image(systemName: "viewfinder").frame(width: 44, height: 44)
            }.accessibilityLabel("Scan recipient")
        }
        .font(.subheadline.weight(.semibold))
        .buttonStyle(.borderless)
    }

    private var sendAction: some View {
        Group {
            if unresolved {
                Button("Check transfer status") {
                    Task {
                        if usingTron { await tron.check() } else { await backend.refreshHistory() }
                        openHistory()
                    }
                }.buttonStyle(NoraButton()).disabled(busy || (usingTron && tron.checkingStatus))
            } else if usingTron && tron.address == nil {
                Button("Open wallet settings", action: openWallet).buttonStyle(NoraButton())
            } else if !usingTron && backend.endpoint == nil {
                Button("Open backend settings", action: openConnection).buttonStyle(NoraButton())
            } else {
                ThemeAction(theme: theme, title: busy ? "Checking network…" : "Review transfer",
                            icon: theme == .circuit ? "arrow.up.right.circle" : "arrow.right") {
                    amountFocused = false
                    Task { if usingTron { await tron.review() } else { await backend.review() } }
                }.disabled(!ready).accessibilityIdentifier("theme-review")
            }
        }
        .frame(maxWidth: 460).padding(.horizontal, 20).padding(.vertical, 8)
        .frame(maxWidth: .infinity).background(theme.canvas)
    }

    private var assetPicker: some View {
        NavigationStack {
            List {
                ForEach(([DeviceTronAsset.trx] + tron.tokens).filter { matches("\($0.label) TRON Mainnet \($0.id)") }) { asset in
                    Button {
                        tron.asset = asset
                        usingTron = true
                        picker = false
                    } label: { assetRow(asset.label, asset.name.map { "\($0) · Unverified · TRON Mainnet" } ?? "TRON Mainnet", usingTron && tron.asset == asset) }
                }
                ForEach(backend.assets.filter { matches("\($0.name) \($0.symbol) \($0.network.name)") }) { asset in
                    Button {
                        backend.selected = asset
                        usingTron = false
                        picker = false
                    } label: { assetRow(asset.symbol + " · " + asset.name, asset.network.name, !usingTron && backend.selected == asset) }
                }
            }
            .searchable(text: $search, prompt: "Asset or network")
            .navigationTitle("Choose asset")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { picker = false } }
            }
        }
    }

    private func matches(_ text: String) -> Bool {
        search.isEmpty || text.localizedCaseInsensitiveContains(search)
    }

    private func assetRow(_ title: String, _ subtitle: String, _ selected: Bool) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline).foregroundStyle(NoraColor.text)
                Text(subtitle).font(.subheadline).foregroundStyle(NoraColor.muted)
            }
            Spacer()
            if selected { Image(systemName: "checkmark").accessibilityLabel("Selected") }
        }.frame(minHeight: 48)
    }

    private var scanner: some View {
        NavigationStack {
            Scanner { value in
                scan = false
                fill(value)
            } onError: { message in
                scan = false
                if usingTron { tron.issue = message } else { backend.notice = message }
            }
            .navigationTitle("Scan recipient")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { scan = false } } }
        }
    }

    private func fill(_ input: String) {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if usingTron {
            guard (try? TronNode.addressBytes(value)) != nil else {
                tron.issue = TransferError.recipient.localizedDescription
                return
            }
            tron.issue = nil
            tron.recipient = value
        } else {
            guard backend.selected?.network.accepts(value) == true else {
                backend.notice = TransferError.recipient.localizedDescription
                return
            }
            backend.notice = nil
            backend.recipient = value
        }
    }

    private func tronTotal(_ quote: DeviceTronQuote) -> String? {
        guard quote.asset.contract == nil,
              let display = ExactAmount.display(String(quote.raw + quote.reserve), decimals: 6) else { return nil }
        return "\(display) TRX"
    }
}

private struct FlightReview: View {
    let amount: String
    let from: String
    let to: String
    let network: String
    let contract: String?
    let feeLabel: String
    let fee: String
    let total: String?
    let expected: String?
    let networkCap: String?
    let isTron: Bool
    let notes: [String]
    let buttonTitle: String
    let requiresAcknowledgment: Bool
    let busy: Bool
    let confirm: () async -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.noraTheme) private var theme
    @State private var verifying: String?
    @State private var submitting = false
    @ScaledMetric(relativeTo: .largeTitle) private var reviewScale = 55
    @State private var mainnetAcknowledged = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left").font(.title2.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .background(theme == .circuit ? theme.surface : .clear)
                }.accessibilityLabel("Back").disabled(busy)
                Text("Review transfer").font(theme.type(theme.reviewTitle + 2, theme == .circuit ? .black : .bold))
                    .accessibilityAddTraits(.isHeader)
                reviewArt.frame(height: theme == .lagoon ? 173 : theme == .ember ? 118 : 139)
                Text(amount).font(theme.type(reviewScale * theme.reviewSize / 55, theme == .circuit ? .black : .bold, numbers: true))
                    .lineLimit(1).minimumScaleFactor(0.65).monospacedDigit()
                    .frame(maxWidth: .infinity).padding(.vertical, theme == .circuit ? 16 : 0)
                    .background {
                        if theme == .circuit {
                            Color.clear.modifier(ThemePlate(theme: theme, fill: theme.accent))
                        }
                    }
                summary
                ForEach(notes.indices, id: \.self) { i in
                    Text(notes[i]).font(.footnote).foregroundStyle(theme.muted)
                }
                if requiresAcknowledgment {
                    Toggle("I understand this sends real assets on Mainnet", isOn: $mainnetAcknowledged)
                }
            }.frame(maxWidth: 460).padding(.horizontal, 20).padding(.vertical, 8)
                .frame(maxWidth: .infinity)
        }
        .foregroundStyle(theme.ink)
        .background { ThemeBackground(theme: theme) }
        .accessibilityIdentifier("theme-review-screen")
        .safeAreaInset(edge: .bottom) {
            let disabled = busy || submitting || (requiresAcknowledgment && !mainnetAcknowledged)
            Group {
                if theme == .ember {
                    EmberConfirmTrack(title: busy || submitting ? "Authorizing…" : buttonTitle, disabled: disabled) {
                        submit()
                    }
                } else {
                    ThemeAction(theme: theme, title: busy || submitting ? "Authorizing…" : buttonTitle, icon: "faceid", review: true) {
                        submit()
                    }.disabled(disabled)
                }
            }.frame(maxWidth: 460).padding(.horizontal, 20).padding(.top, 12).padding(.bottom, theme == .ember ? 49 : theme == .lagoon ? 34 : 24)
                .frame(maxWidth: .infinity).background(theme.canvas)
        }
        .interactiveDismissDisabled(busy)
        .sheet(item: Binding(get: { verifying.map { AddressValue(text: $0) } },
                             set: { verifying = $0?.text })) { entry in
            VStack(alignment: .leading, spacing: 20) {
                Text("Verify full address").font(.title2.bold())
                Text(entry.text).font(.body.monospaced()).textSelection(.enabled)
                Button("Done") { verifying = nil }
            }.padding(24).presentationDetents([.medium])
        }
    }

    private func submit() {
        guard !submitting && !busy else { return }
        submitting = true
        Task {
            defer { submitting = false }
            await confirm()
        }
    }

    private struct AddressValue: Identifiable {
        let text: String
        var id: String { text }
    }

    @ViewBuilder private var reviewArt: some View {
        switch theme {
        case .lagoon: ThemeArtwork(kind: .lagoon(review: true))
        case .ember: ThemeArtwork(kind: .route)
        case .circuit: ThemeArtwork(kind: .coin(tron: isTron))
        }
    }

    private var summary: some View {
        VStack(spacing: 0) {
            Button { verifying = from } label: { row("From", short(from), "person") }
                .buttonStyle(.plain).accessibilityValue(from)
            Divider()
            Button { verifying = to } label: { row("To", short(to), "arrow.right") }
                .buttonStyle(.plain).accessibilityValue(to)
            Divider()
            row("Network", network, "square.3.layers.3d")
            if let contract {
                Divider()
                Button { verifying = contract } label: { row("Contract", short(contract), "doc.text") }.buttonStyle(.plain)
            }
            Divider()
            if let expected {
                row("Expected TRX burn", expected, "flame")
                Divider()
            }
            row(feeLabel, fee, "cylinder.split.1x2")
            if let networkCap {
                Divider()
                row("Contract Energy cap", networkCap, "gauge.with.dots.needle.67percent")
            }
            if let total {
                if theme == .circuit {
                    Path { line in line.move(to: .zero); line.addLine(to: CGPoint(x: 460, y: 0)) }
                        .stroke(.white, style: StrokeStyle(lineWidth: 1, dash: [5, 4])).frame(height: 1).clipped()
                } else { Divider() }
                row("Total", total, "calculator", total: true)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 7)
        .foregroundStyle(theme == .circuit ? .white : theme.ink)
        .background {
            if theme == .circuit {
                Chamfer(corner: 15).fill(.black)
                    .overlay(alignment: .leading) { Circle().fill(theme.canvas).frame(width: 26).offset(x: -13) }
                    .overlay(alignment: .trailing) { Circle().fill(theme.canvas).frame(width: 26).offset(x: 13) }
                    .clipped()
            } else {
                Color.clear.modifier(ThemePlate(theme: theme, fill: theme.surface))
            }
        }
    }

    private func short(_ value: String) -> String {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--nora-theme-fixture") {
            if value == FixtureAPI.sender { return "TLa8…Wq4e" }
            if value == FixtureAPI.recipient { return "TQ7f…9M2k" }
        }
        #endif
        guard value.count > 20 else { return value }
        return String(value.prefix(7)) + "…" + String(value.suffix(6))
    }

    private func row(_ label: String, _ value: String, _ icon: String, total: Bool = false) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).frame(width: 24).accessibilityHidden(true)
            Text(label)
            Spacer(minLength: 4)
            Text(value).multilineTextAlignment(.trailing).monospacedDigit()
                .foregroundStyle(total && theme == .ember ? theme.accent : (theme == .circuit ? .white : theme.ink))
        }.font(theme.type(total ? 17 : 16, total || theme == .circuit ? .bold : .medium))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
    }
}
