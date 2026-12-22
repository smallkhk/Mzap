import SwiftUI
import UIKit

struct UnifiedSendView: View {
    @ObservedObject var backend: SendModel
    @ObservedObject var tron: DeviceTronModel
    @Binding var usingTron: Bool
    let openHistory: () -> Void
    let openSettings: () -> Void
    @State private var picker = false
    @State private var scan = false
    @State private var search = ""
    @State private var saveRecipient = false
    @State private var recipientLabel = ""
    @FocusState private var amountFocused: Bool
    @ScaledMetric(relativeTo: .largeTitle) private var amountSize = 58

    private var amount: Binding<String> { usingTron ? $tron.amount : $backend.amount }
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
    private var unresolved: Bool { usingTron ? tron.pending != nil : backend.unresolved != nil }
    private var ready: Bool { usingTron ? tron.canReview : backend.canReview }
    private var notice: String? { usingTron ? tron.issue : backend.notice }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 8) {
                    heading
                    FlightArt()
                    assetButton
                    amountEntry
                    recipientPanel
                    if let notice {
                        Label(notice, systemImage: "exclamationmark.circle")
                            .font(.footnote).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .frame(maxWidth: 540)
                .padding(.horizontal, 20).padding(.vertical, 12).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(NoraColor.canvas)
            .safeAreaInset(edge: .bottom) { sendAction }
            .task(id: (tron.address ?? "") + "/" + tron.asset.id) { await tron.refresh() }
            .sheet(isPresented: $picker) { assetPicker }
            .sheet(isPresented: $scan) { scanner }
            .sheet(item: $tron.quote) { quote in
                FlightReview(
                    amount: "\(quote.display) \(quote.asset.label)", from: quote.sender, to: quote.recipient,
                    network: "TRON Mainnet",
                    contract: quote.asset.contract, feeLabel: "Fee reserve",
                    fee: "\(ExactAmount.display(String(quote.reserve), decimals: 6) ?? "—") TRX",
                    total: tronTotal(quote), notes: ["This sends real assets from the wallet on this iPhone."],
                    buttonTitle: "Send on Mainnet", requiresAcknowledgment: false, busy: tron.busy
                ) {
                    await tron.send(quote)
                    if tron.pending != nil {
                        openHistory()
                        await tron.refresh()
                    }
                }
            }
            .sheet(item: $backend.quote) { quote in
                FlightReview(
                    amount: "\(quote.amountDisplay) \(quote.symbol)", from: quote.from, to: quote.to,
                    network: "\(quote.network.name) · \(quote.network.environment)",
                    contract: quote.contractAddress, feeLabel: "Estimated network fee",
                    fee: "\(quote.estimatedFeeDisplay) \(quote.nativeSymbol)",
                    total: nil, notes: quote.warnings,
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
            Text("Send")
                .font(.largeTitle.weight(.bold))
                .accessibilityAddTraits(.isHeader)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var wordmark: some View {
        HStack(spacing: 6) {
            NoraMark(size: 36)
            Text("Nora").font(.title2.weight(.bold))
        }
        .accessibilityElement(children: .combine)
    }

    private var networkBadge: some View {
        Label(network, systemImage: usingTron ? "triangle" : "network")
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(NoraColor.surface, in: Capsule())
            .overlay { Capsule().strokeBorder(NoraColor.border) }
    }

    private var assetButton: some View {
        Button {
            amountFocused = false
            search = ""
            picker = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: usingTron ? "triangle" : "hexagon")
                    .foregroundStyle(usingTron ? NoraColor.tron : NoraColor.action)
                Text(symbol).font(.headline)
                Spacer(minLength: 16)
                Image(systemName: "chevron.down").font(.subheadline.weight(.semibold))
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            .frame(minHeight: 48).frame(maxWidth: 300)
            .background(NoraColor.surface, in: Capsule())
            .overlay { Capsule().strokeBorder(NoraColor.border) }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Asset, \(symbol)")
    }

    private var amountEntry: some View {
        VStack(spacing: 0) {
            TextField("0.00", text: amount)
                .focused($amountFocused).keyboardType(.decimalPad)
                .multilineTextAlignment(.center)
                .font(.system(size: amountSize, weight: .bold))
                .monospacedDigit()
                .minimumScaleFactor(0.5)
                .accessibilityLabel("Amount")
            if let summary {
                Text(summary).font(.subheadline.weight(.medium)).foregroundStyle(NoraColor.muted)
            } else if usingTron && tron.address == nil {
                Text("Import a TRON wallet in Settings.").font(.subheadline).foregroundStyle(NoraColor.muted)
            } else {
                Text("Balance unavailable").font(.subheadline).foregroundStyle(NoraColor.muted)
            }
        }
        .padding(.vertical, 8)
    }

    private var recipientPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Recipient").font(.headline)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { recipientField.frame(minWidth: 120); recipientActions }
                VStack(alignment: .leading, spacing: 4) { recipientField; recipientActions }
            }
            .padding(.horizontal, 12)
            .background(NoraColor.canvas, in: RoundedRectangle(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(NoraColor.border).allowsHitTesting(false) }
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
        .padding(16)
        .background(NoraColor.surface, in: RoundedRectangle(cornerRadius: 24))
    }

    private var recipientField: some View {
        TextField("Wallet address", text: recipient)
            .font(.body.monospaced())
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .frame(minHeight: 48).accessibilityLabel("Recipient address")
    }

    private var recipientActions: some View {
        HStack(spacing: 8) {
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
                }.buttonStyle(NoraButton()).disabled(busy)
            } else if usingTron && tron.address == nil {
                Button("Open wallet settings", action: openSettings).buttonStyle(NoraButton())
            } else if !usingTron && backend.endpoint == nil {
                Button("Open backend settings", action: openSettings).buttonStyle(NoraButton())
            } else {
                Button {
                    amountFocused = false
                    Task { if usingTron { await tron.review() } else { await backend.review() } }
                } label: {
                    HStack {
                        Spacer()
                        Text(busy ? "Checking network…" : "Review transfer")
                        Spacer()
                        Image(systemName: "arrow.right")
                    }
                }.buttonStyle(NoraButton()).disabled(!ready)
            }
        }
        .frame(maxWidth: 540).padding(.horizontal, 20).padding(.vertical, 8)
        .frame(maxWidth: .infinity).background(NoraColor.canvas)
    }

    private var assetPicker: some View {
        NavigationStack {
            List {
                ForEach(([DeviceTronAsset.trx] + tron.tokens).filter { matches("\($0.label) TRON Mainnet \($0.id)") }) { asset in
                    Button {
                        tron.asset = asset
                        usingTron = true
                        picker = false
                    } label: { assetRow(asset.label, "TRON Mainnet", usingTron && tron.asset == asset) }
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

private struct FlightArt: View {
    var body: some View {
        Color(red: 0.75, green: 0.96, blue: 0.91)
            .overlay {
                Image("FlightHero").resizable().scaledToFill()
            }
            .frame(height: 160)
            .clipShape(.rect(cornerRadius: 24))
            .accessibilityHidden(true)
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
    let notes: [String]
    let buttonTitle: String
    let requiresAcknowledgment: Bool
    let busy: Bool
    let confirm: () async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var mainnetAcknowledged = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    FlightArt()
                    Text(amount).font(.largeTitle.weight(.bold)).monospacedDigit()
                        .multilineTextAlignment(.center)
                    VStack(alignment: .leading, spacing: 12) {
                        AddressDetail(title: "From", value: from)
                        Divider()
                        AddressDetail(title: "To", value: to)
                        Divider()
                        LabeledContent("Network", value: network)
                        if let contract { AddressDetail(title: "Token contract", value: contract) }
                        Divider()
                        LabeledContent(feeLabel, value: fee).monospacedDigit()
                        if let total {
                            Divider()
                            LabeledContent("Total including reserve", value: total)
                                .monospacedDigit().fontWeight(.semibold)
                        }
                    }.noraCard()
                    ForEach(notes.indices, id: \.self) { i in
                        Text(notes[i]).font(.footnote).foregroundStyle(NoraColor.muted)
                    }
                    if requiresAcknowledgment {
                        Toggle("I understand this sends real assets on Mainnet", isOn: $mainnetAcknowledged)
                    }
                }
                .frame(maxWidth: 540).padding(20).frame(maxWidth: .infinity)
            }
            .background(NoraColor.canvas)
            .navigationTitle("Review transfer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Edit") { dismiss() }.disabled(busy) }
            }
            .safeAreaInset(edge: .bottom) {
                Button(busy ? "Authorizing…" : buttonTitle) { Task { await confirm() } }
                    .buttonStyle(NoraButton())
                    .disabled(busy || (requiresAcknowledgment && !mainnetAcknowledged))
                    .frame(maxWidth: 540).padding(.horizontal, 20).padding(.vertical, 8)
                    .frame(maxWidth: .infinity).background(NoraColor.canvas)
            }
        }
        .interactiveDismissDisabled(busy)
    }
}
