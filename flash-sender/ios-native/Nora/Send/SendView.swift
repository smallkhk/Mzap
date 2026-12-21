import SwiftUI
import UIKit

struct SendView: View {
    @ObservedObject var model: SendModel
    var openHistory: () -> Void = {}
    @State private var picker = false
    @State private var scanner = false
    @State private var reveal = false
    @State private var saving = false
    @State private var recipientLabel = ""
    @State private var search = ""
    @State private var readinessRetry = 0
    @ScaledMetric(relativeTo: .largeTitle) private var heroSize = 38

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .top) {
                        Label("Server-held wallet", systemImage: "wallet.bifold")
                            .foregroundStyle(NoraColor.muted)
                        Spacer()
                        EnvironmentBadge(text: model.selected?.network.environment ?? "BACKEND")
                    }.font(.subheadline)
                    assetCard
                    recipientCard
                    amountCard
                    if let notice = model.notice {
                        Label(notice, systemImage: "exclamationmark.circle")
                            .font(.subheadline).foregroundStyle(NoraColor.muted)
                    }
                }
                .frame(maxWidth: 560)
                .padding(.horizontal, 20).padding(.vertical, 12)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(NoraColor.canvas)
            .navigationTitle("Send")
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    if model.busy, model.unresolved != nil {
                        Label("Submitting", systemImage: "arrow.up.circle")
                    } else if let reference = model.unresolved {
                        Text(model.records.first(where: { $0.clientRef == reference })?.label
                             ?? TransferError.ambiguous.localizedDescription)
                            .font(.subheadline)
                        Button("Check status") {
                            Task { await model.refreshHistory(); openHistory() }
                        }.buttonStyle(NoraButton())
                    } else {
                        Button(model.busy ? "Checking transfer…" : "Review transfer") {
                            Task { await model.review() }
                        }
                        .buttonStyle(NoraButton())
                        .disabled(!model.canReview)
                        .accessibilityIdentifier("review")
                    }
                }
                .frame(maxWidth: 560)
                .padding(.horizontal, 20).padding(.vertical, 8)
                .frame(maxWidth: .infinity)
                .background(NoraColor.canvas)
            }
            .task(id: model.readinessKey + "|\(readinessRetry)") { await model.checkReadiness() }
            .sheet(isPresented: $picker) { assetPicker }
            .sheet(item: $model.quote) { quote in
                ReviewView(quote: quote, model: model, openHistory: openHistory)
                    .presentationDetents([.large])
            }
            .sheet(isPresented: $scanner) { scannerSheet }
            .alert("Save recipient", isPresented: $saving) {
                TextField("Label", text: $recipientLabel)
                Button("Save") { model.remember(recipientLabel) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Save this address on this device for \(model.selected?.network.name ?? "this network").")
            }
        }
    }

    private var assetCard: some View {
        Button {
            search = ""
            picker = true
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: model.selected?.network.isTron == true ? "triangle" : "circle.grid.2x2")
                        .foregroundStyle(model.selected?.network.isTron == true ? NoraColor.tron : NoraColor.action)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(model.selected?.name ?? "Choose asset").font(.headline)
                        if let asset = model.selected {
                            Text("\(asset.network.isTron ? "TRON" : asset.network.name) · \(asset.kind)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(asset.network.isTron ? NoraColor.tron : NoraColor.muted)
                        }
                    }
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down").accessibilityHidden(true)
                }
                Text(model.wallet?.asset.map { "\($0.formatted) \($0.symbol)" } ?? "Balance unavailable")
                    .font(.system(size: model.wallet?.asset == nil ? 19 : heroSize, weight: .semibold))
                    .monospacedDigit()
                if let limit = model.wallet?.limit {
                    Text("Per-transfer limit \(limit.maxPerTx) \(model.selected?.symbol ?? "")")
                        .font(.subheadline).foregroundStyle(NoraColor.muted)
                }
                if let native = model.wallet?.native {
                    Text("\(native.formatted) \(native.symbol) in fee wallet")
                        .font(.subheadline.monospacedDigit()).foregroundStyle(NoraColor.muted)
                }
            }.noraCard()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(model.selected.map { "\($0.name), \($0.symbol), \($0.network.name), \($0.kind)" } ?? "Choose asset")
        .accessibilityValue(model.wallet?.asset.map { "\($0.formatted) \($0.symbol)" } ?? "Balance unavailable")
        .accessibilityIdentifier("asset-picker")
    }

    private var recipientCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Recipient").font(.headline)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { recipientInput; recipientActions }
                VStack(alignment: .leading, spacing: 4) { recipientInput; recipientActions }
            }
            if !model.recipient.isEmpty {
                if reveal { AddressDetail(title: "Full recipient address", value: model.trimmedRecipient) }
                Button(reveal ? "Hide full address" : "Show full address") { reveal.toggle() }
                    .frame(minHeight: 44)
            }
            if model.selected?.network.accepts(model.trimmedRecipient) == true {
                Button("Save recipient") {
                    recipientLabel = ""
                    saving = true
                }.frame(minHeight: 44)
            } else if !model.recipient.isEmpty {
                Text("Enter an address for the selected network. Payment links are unsupported.")
                    .font(.caption).foregroundStyle(NoraColor.muted)
            }
            if !model.includedRecipients.isEmpty {
                Text("Quick Send").font(.subheadline.weight(.semibold))
                ForEach(model.includedRecipients) { item in
                    HStack {
                        Button(item.label) { model.recipient = item.address }.frame(minHeight: 44)
                        Spacer()
                        Button(role: .destructive) { model.delete(item.id) } label: {
                            Image(systemName: "trash").frame(minWidth: 44, minHeight: 44)
                        }.accessibilityLabel("Delete \(item.label)")
                    }
                }
            }
        }.noraCard()
    }

    private var recipientInput: some View {
        TextField("Wallet address", text: $model.recipient)
            .font(.body.monospaced()).textInputAutocapitalization(.never).autocorrectionDisabled()
            .frame(minWidth: 140, minHeight: 44)
            .accessibilityLabel("Recipient address").accessibilityIdentifier("recipient")
    }

    private var recipientActions: some View {
        HStack(spacing: 12) {
            Button("Paste") {
                if let value = UIPasteboard.general.string { fillAddress(value) }
            }.frame(minWidth: 44, minHeight: 44)
            Button("Scan") { scanner = true }.frame(minWidth: 44, minHeight: 44)
        }.font(.subheadline.weight(.semibold))
    }

    private func fillAddress(_ value: String) {
        let address = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard model.selected?.network.accepts(address) == true else {
            model.notice = "This address or payment link does not match the selected network."
            return
        }
        model.notice = nil
        model.recipient = address
    }

    private var scannerSheet: some View {
        NavigationStack {
            #if DEBUG
            if model.fixture {
                Button("Use fixture QR address") {
                    scanner = false
                    fillAddress(FixtureAPI.recipient)
                }.frame(minHeight: 44)
            } else {
                camera
            }
            #else
            camera
            #endif
        }
    }

    private var camera: some View {
            Scanner { text in
                scanner = false
                fillAddress(text)
            } onError: { reason in
                scanner = false
                model.notice = reason
            }
            .navigationTitle("Scan recipient")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { scanner = false } } }
    }

    private var amountCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Amount").font(.headline)
            HStack {
                TextField("0.00", text: $model.amount)
                    .font(.title2.monospacedDigit()).keyboardType(.decimalPad)
                    .frame(minHeight: 44).accessibilityLabel("Amount").accessibilityIdentifier("amount")
                Text(model.selected?.symbol ?? "").font(.subheadline.weight(.semibold))
                if let max = model.tokenMax {
                    Button("Max") { model.amount = max }
                        .font(.subheadline.weight(.semibold)).frame(minWidth: 44, minHeight: 44)
                }
            }
            if let asset = model.selected, !model.amount.isEmpty,
               ExactAmount.baseUnits(model.amount, decimals: asset.decimals) == nil {
                Text("Enter a positive amount with up to \(asset.decimals) decimal places.")
                    .font(.caption).foregroundStyle(NoraColor.muted)
            }
            if model.selected?.network.isTron == true, model.selected?.isNative == false {
                Divider()
                Label("Fee readiness", systemImage: "bolt").font(.subheadline.weight(.semibold))
                if let issue = model.readinessIssue {
                    Text(issue).font(.caption).foregroundStyle(NoraColor.muted)
                    Button("Check fee again") { readinessRetry += 1 }.frame(minHeight: 44)
                } else if let readiness = model.readiness {
                    Text("Fee resources checked · estimated burn \(readiness.estimatedFeeDisplay) TRX")
                        .font(.caption).foregroundStyle(NoraColor.muted)
                    Text("Total fee bound · \(readiness.feeCapDisplay) TRX")
                        .font(.caption.monospacedDigit()).foregroundStyle(NoraColor.muted)
                } else {
                    Text(model.wallet?.native.map { "\($0.formatted) TRX available. Enter transfer details to check fees." }
                         ?? "TRX balance and resources unavailable.")
                        .font(.caption).foregroundStyle(NoraColor.muted)
                }
            }
            if model.wallet?.limit == nil {
                Text("A verified wallet balance and spending permission are required.")
                    .font(.caption).foregroundStyle(NoraColor.muted)
            }
        }.noraCard()
    }

    private var assetPicker: some View {
        NavigationStack {
            List(model.assets.filter {
                search.isEmpty || "\($0.name) \($0.symbol) \($0.network.name)".localizedCaseInsensitiveContains(search)
            }) { asset in
                Button {
                    model.selected = asset
                    picker = false
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(asset.name) · \(asset.symbol)").font(.headline)
                        Text("\(asset.network.name) · \(asset.kind) · \(asset.network.environment)")
                            .font(.subheadline).foregroundStyle(NoraColor.muted)
                        if let contract = asset.contractAddress {
                            Text("Unverified token · \(contract)").font(.caption.monospaced())
                        }
                    }.padding(.vertical, 6)
                }.tint(NoraColor.text)
            }
            .overlay {
                if model.assets.isEmpty {
                    ContentUnavailableView("No testnet assets", systemImage: "tray",
                                           description: Text("Check the backend connection in Settings."))
                }
            }
            .searchable(text: $search)
            .navigationTitle("Choose asset")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { picker = false } } }
        }
    }
}

struct ReviewView: View {
    let quote: Quote
    @ObservedObject var model: SendModel
    let openHistory: () -> Void
    @State private var mainnetAcknowledged = false
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .largeTitle) private var heroSize = 38

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if model.fixture { EnvironmentBadge(text: "FIXTURE · NO FUNDS") }
                    EnvironmentBadge(text: quote.network.environment)
                    Text("\(quote.amountDisplay) \(quote.symbol)")
                        .font(.system(size: heroSize, weight: .semibold)).monospacedDigit()
                    Text(quote.network.name).foregroundStyle(quote.network.isTron ? NoraColor.tron : NoraColor.muted)
                    VStack(alignment: .leading, spacing: 12) {
                        AddressDetail(title: "From · server-held wallet", value: quote.from)
                        Divider()
                        AddressDetail(title: "To", value: quote.to)
                        if let contract = quote.contractAddress {
                            DisclosureGroup("Token contract") { AddressDetail(title: "Contract", value: contract) }
                        }
                    }.noraCard()
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Network fee").font(.headline)
                        Text("Estimated \(quote.network.isTron ? "TRX burn" : "fee") · \(quote.estimatedFeeDisplay) \(quote.nativeSymbol)")
                            .monospacedDigit()
                        if let cap = quote.feeCapDisplay {
                            Text("Total fee bound · \(cap) \(quote.nativeSymbol)").monospacedDigit()
                        }
                        if let cap = quote.contractFeeCapDisplay {
                            Text("Contract fee cap · \(cap) \(quote.nativeSymbol)").monospacedDigit()
                        }
                        if let energy = quote.energy { Text("Energy · \(energy)") }
                        if let bandwidth = quote.bandwidth { Text("Bandwidth · \(bandwidth)") }
                        if let expiry = quote.expiresAt {
                            Text("Valid until \(expiry.formatted(date: .omitted, time: .standard))")
                                .foregroundStyle(NoraColor.muted)
                        }
                    }.noraCard()
                    if let notice = model.notice { Text(notice).font(.footnote).foregroundStyle(NoraColor.muted) }
                    if !quote.network.isTestnet {
                        Toggle("I understand this transfers real assets on Mainnet", isOn: $mainnetAcknowledged)
                    }
                    ForEach(quote.warnings.indices, id: \.self) { Text(quote.warnings[$0]).font(.footnote) }
                }.frame(maxWidth: 560).padding(20).frame(maxWidth: .infinity)
            }
            .background(NoraColor.canvas)
            .navigationTitle("Review transfer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Edit") { dismiss() }.disabled(model.busy)
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button(model.busy ? "Submitting…" : "Confirm and send") {
                    Task {
                        await model.send(quote)
                        if model.unresolved != nil || model.records.contains(where: { $0.clientRef == quote.id }) {
                            openHistory()
                        }
                    }
                }.buttonStyle(NoraButton()).disabled(model.busy || (!quote.network.isTestnet && !mainnetAcknowledged))
                    .accessibilityIdentifier("confirm")
                    .frame(maxWidth: 560).padding(.horizontal, 20).padding(.vertical, 8)
                    .frame(maxWidth: .infinity).background(NoraColor.canvas)
            }
        }
        .interactiveDismissDisabled(model.busy)
    }
}

#if DEBUG
private struct SendPreview: View {
    @StateObject private var model = SendModel(preview: true)

    var body: some View {
        SendView(model: model)
            .task {
                await model.refresh()
                model.recipient = FixtureAPI.recipient
                model.amount = "12.5"
            }
            .safeAreaInset(edge: .top) { EnvironmentBadge(text: "FIXTURE · NO FUNDS") }
    }
}

#Preview("Shasta Send · Dark") {
    SendPreview().preferredColorScheme(.dark)
}

#Preview("Shasta Send · Light") {
    SendPreview().preferredColorScheme(.light)
}
#endif
