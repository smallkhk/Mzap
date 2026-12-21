import SwiftUI
import UIKit

@MainActor
final class DeviceTronModel: ObservableObject {
    @Published private(set) var address = Store.load(String.self, "nora.tron.address")
    @Published private(set) var tokens = Store.load([DeviceTronAsset].self, "nora.tron.tokens") ?? []
    @Published var asset = DeviceTronAsset.trx { didSet { draftChanged() } }
    @Published var recipient = "" { didSet { draftChanged() } }
    @Published var amount = "" { didSet { draftChanged() } }
    @Published private(set) var balance: String?
    @Published private(set) var attempts: [DeviceTronAttempt] = []
    @Published var quote: DeviceTronQuote?
    @Published var issue: String?
    @Published private(set) var busy = false
    private let service = TronNode()
    private var ledgerIssue = false

    init() {
        do {
            let path = try ledger()
            if FileManager.default.fileExists(atPath: path.path) {
                attempts = try JSONDecoder().decode([DeviceTronAttempt].self, from: Data(contentsOf: path))
            }
        } catch { ledgerIssue = true }
    }

    private func ledger() throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                    appropriateFor: nil, create: true).appendingPathComponent("tron-mainnet-ledger.json")
    }

    private func persist(_ records: [DeviceTronAttempt]) throws {
        try JSONEncoder().encode(records).write(to: ledger(), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        attempts = records
    }

    var pending: DeviceTronAttempt? { attempts.first { $0.sender == address && $0.state.outstanding } }
    var validDraft: Bool { address != nil && rawAmount != nil && (try? TronNode.addressBytes(trimmedRecipient)) != nil }
    var canReview: Bool { validDraft && !busy && pending == nil && !ledgerIssue }
    private var trimmedRecipient: String { recipient.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var rawAmount: UInt64? {
        ExactAmount.baseUnits(amount, decimals: asset.decimals).flatMap(UInt64.init)
    }

    private func draftChanged() { quote = nil }

    func importWallet(_ secret: String) throws {
        guard address == nil, !busy else { throw LocalTronError.wrongWallet }
        let imported = try DeviceTronKey.install(secret)
        Store.save(imported, "nora.tron.address")
        address = imported
        issue = nil
    }

    func disconnect() {
        guard !busy, pending == nil, let address else { return }
        do {
            try DeviceTronKey.remove(address: address)
            Store.clear("nora.tron.address")
            self.address = nil
            recipient = ""
            amount = ""
            asset = .trx
            balance = nil
        } catch { issue = error.localizedDescription }
    }

    func addToken(_ input: String) async throws {
        guard let address, !busy else { throw LocalTronError.wrongWallet }
        busy = true
        defer { busy = false }
        let token = try await service.token(input.trimmingCharacters(in: .whitespacesAndNewlines), owner: address)
        if !tokens.contains(where: { $0.id == token.id }) {
            tokens.append(token)
            Store.save(tokens, "nora.tron.tokens")
        }
        asset = token
    }

    func refresh() async {
        guard let address else { return }
        let selected = asset
        balance = nil
        guard let result = try? await service.balances(selected, owner: address),
              self.address == address, asset == selected, !Task.isCancelled else { return }
        balance = ExactAmount.display(String(result.token), decimals: selected.decimals)
    }

    func review() async {
        guard canReview, let address, let rawAmount else { return }
        let draft = (asset, trimmedRecipient, amount)
        busy = true
        issue = nil
        defer { busy = false }
        do {
            let result = try await service.quote(sender: address, recipient: draft.1, asset: draft.0, raw: rawAmount)
            guard asset == draft.0, trimmedRecipient == draft.1, amount == draft.2 else { return }
            quote = result
        } catch { issue = error.localizedDescription }
    }

    func send(_ approved: DeviceTronQuote) async {
        guard quote?.id == approved.id, !busy, pending == nil, !ledgerIssue, address == approved.sender else { return }
        busy = true
        issue = nil
        defer { busy = false }
        do {
            let result = try await service.sign(approved)
            guard quote?.id == approved.id else { throw TransferError.quoteChanged }
            let record = DeviceTronAttempt(id: result.id, sender: approved.sender, recipient: approved.recipient,
                                           asset: approved.asset, amount: String(approved.raw), createdAt: Date(),
                                           state: .checking)
            try persist([record] + attempts)
            quote = nil
            amount = ""
            if (try? await service.broadcast(id: result.id, payload: result.payload)) == true {
                var changed = attempts
                changed[0].state = .pending
                try persist(changed)
            }
        } catch {
            quote = nil
            issue = error.localizedDescription
        }
    }

    func check() async {
        guard !busy, let pending else { return }
        busy = true
        defer { busy = false }
        do {
            let updated = try await service.reconcile(pending)
            try persist(attempts.map { $0.id == updated.id ? updated : $0 })
        } catch { issue = error.localizedDescription }
    }
}

struct TronDesk: View {
    @StateObject private var model = DeviceTronModel()
    @State private var showImport = false
    @State private var showToken = false
    @State private var showScanner = false
    @State private var showWallet = false
    @State private var confirmRemove = false
    @State private var showActivity = false
    @ScaledMetric(relativeTo: .largeTitle) private var titleSize = 52

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    heading
                    if let address = model.address {
                        wallet(address)
                        if let pending = model.pending { activity(pending) }
                        form
                    } else {
                        Text("Send TRX and TRC‑20 tokens with a wallet on this iPhone.")
                            .font(.title3).foregroundStyle(.secondary)
                        Button("Import TRON wallet") { showImport = true }
                            .buttonStyle(NoraButton())
                        Text("Network fees are paid in TRX.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if let issue = model.issue {
                        Label(issue, systemImage: "exclamationmark.circle").font(.footnote)
                    }
                }
                .frame(maxWidth: 560, alignment: .leading)
                .padding(.horizontal, 22).padding(.vertical, 18)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(uiColor: .systemBackground))
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                if model.address != nil && model.pending == nil {
                    Button(model.busy ? "Checking network…" : "Review transfer") {
                        Task { await model.review() }
                    }
                    .buttonStyle(NoraButton())
                    .disabled(!model.canReview)
                    .frame(maxWidth: 560).padding(.horizontal, 22).padding(.vertical, 8)
                    .frame(maxWidth: .infinity).background(.bar)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    HStack(spacing: 6) { NoraMark(size: 22); Text("Nora").font(.headline) }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { showActivity = true } label: { Image(systemName: "clock.arrow.circlepath") }
                        .accessibilityLabel("TRON activity")
                    if model.address != nil {
                        Button { showWallet = true } label: { Image(systemName: "wallet.bifold") }
                            .accessibilityLabel("Manage TRON wallet")
                    }
                }
            }
            .task(id: (model.address ?? "") + model.asset.id) { await model.refresh() }
            .sheet(isPresented: $showImport) {
                TronInputSheet(title: "Import TRON wallet", prompt: "Private key or 12 recovery words", secure: true) {
                    try model.importWallet($0)
                }
            }
            .sheet(isPresented: $showToken) {
                TronInputSheet(title: "Add TRC‑20 token", prompt: "Verified contract address", secure: false) {
                    try await model.addToken($0)
                }
            }
            .sheet(isPresented: $showScanner) {
                NavigationStack {
                    Scanner { address in
                        showScanner = false
                        if (try? TronNode.addressBytes(address)) != nil { model.recipient = address }
                        else { model.issue = TransferError.recipient.localizedDescription }
                    } onError: { message in showScanner = false; model.issue = message }
                    .navigationTitle("Scan TRON address").toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showScanner = false } }
                    }
                }
            }
            .sheet(isPresented: $showWallet) {
                NavigationStack {
                    List {
                        if let address = model.address { AddressDetail(title: "TRON Mainnet address", value: address) }
                        Button("Remove wallet from this iPhone", role: .destructive) { confirmRemove = true }
                            .disabled(model.pending != nil)
                    }
                    .navigationTitle("TRON wallet")
                    .confirmationDialog("Remove the local wallet?", isPresented: $confirmRemove, titleVisibility: .visible) {
                        Button("Remove wallet", role: .destructive) { model.disconnect(); showWallet = false }
                    } message: { Text("You will need the original private key or recovery phrase to import it again.") }
                }
            }
            .sheet(isPresented: $showActivity) {
                NavigationStack {
                    List(model.attempts.filter { $0.sender == model.address }) { attempt in activity(attempt) }
                        .overlay {
                            if model.attempts.filter({ $0.sender == model.address }).isEmpty {
                                ContentUnavailableView("No TRON transfers", systemImage: "clock")
                            }
                        }
                        .navigationTitle("TRON activity")
                        .refreshable { await model.check() }
                }
            }
            .sheet(item: $model.quote) { approved in review(approved) }
        }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("TRON  /  MAINNET", systemImage: "triangle.fill")
                .font(.caption.weight(.bold).monospaced()).tracking(1.2)
                .foregroundStyle(NoraColor.tron)
            Text("Send on TRON")
                .font(.system(size: titleSize, weight: .regular, design: .serif))
                .tracking(-2)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private func wallet(_ address: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("On this iPhone", systemImage: "iphone")
                    .font(.subheadline.weight(.medium))
                Spacer()
                Button { UIPasteboard.general.string = address } label: {
                    Label("Copy wallet address", systemImage: "square.on.square").labelStyle(.iconOnly)
                        .frame(width: 44, height: 44)
                }.tint(.white)
            }
            Text(address).font(.caption.monospaced()).textSelection(.enabled)
            Text(model.balance.map { "\($0)  \(model.asset.label)" } ?? "Balance unavailable")
                .font(.title2.monospacedDigit()).accessibilityAddTraits(.isHeader)
        }
        .foregroundStyle(.white).padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(red: 0.15, green: 0.16, blue: 0.14), in: RoundedRectangle(cornerRadius: 16))
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 12) {
            labeled("Asset") {
                Menu {
                    ForEach([DeviceTronAsset.trx] + model.tokens) { asset in
                        Button(asset.label) { model.asset = asset }
                    }
                    Button("Add token by contract", systemImage: "plus") { showToken = true }
                } label: {
                    HStack {
                        Text(model.asset.label).font(.headline)
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down")
                    }.frame(minHeight: 44)
                }
            }
            Divider()
            labeled("Amount") {
                TextField("0.00", text: $model.amount)
                    .font(.largeTitle.monospacedDigit()).keyboardType(.decimalPad)
                    .frame(minHeight: 52).accessibilityLabel("Amount")
            }
            Divider()
            labeled("Recipient") {
                TextField("TRON address", text: $model.recipient)
                    .font(.body.monospaced()).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .frame(minHeight: 44).accessibilityLabel("Recipient address")
                HStack(spacing: 18) {
                    Button("Paste", systemImage: "document.on.clipboard") {
                        if let value = UIPasteboard.general.string { model.recipient = value }
                    }.frame(minHeight: 44)
                    Button("Scan", systemImage: "qrcode.viewfinder") { showScanner = true }.frame(minHeight: 44)
                }.font(.subheadline.weight(.semibold))
            }
        }
    }

    private func labeled<Content: View>(_ text: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(text).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            content()
        }
    }

    private func review(_ approved: DeviceTronQuote) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("TRON MAINNET").font(.caption.monospaced().weight(.bold))
                    Text(approved.display).font(.largeTitle.monospacedDigit())
                    Text(approved.asset.label).font(.headline)
                    AddressDetail(title: "From this iPhone", value: approved.sender)
                    AddressDetail(title: "Recipient", value: approved.recipient)
                    if let contract = approved.asset.contract {
                        AddressDetail(title: "Unverified token contract", value: contract)
                    }
                    Divider()
                    if let reserve = ExactAmount.display(String(approved.reserve), decimals: 6) {
                        Text("TRX fee reserve · \(reserve) TRX").monospacedDigit()
                    }
                    if let cap = ExactAmount.display(String(approved.energyCap), decimals: 6), approved.energy > 0 {
                        Text("Contract Energy cap · \(cap) TRX").monospacedDigit()
                    }
                    Text("This sends real assets on TRON Mainnet.")
                        .font(.footnote).foregroundStyle(.secondary)
                }.frame(maxWidth: 560, alignment: .leading).padding(22).frame(maxWidth: .infinity)
            }
            .navigationTitle("Review transfer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Edit") { model.quote = nil }.disabled(model.busy) }
            }
            .safeAreaInset(edge: .bottom) {
                Button(model.busy ? "Authorizing…" : "Send on Mainnet") { Task { await model.send(approved) } }
                    .buttonStyle(NoraButton()).disabled(model.busy)
                    .padding(.horizontal, 22).padding(.vertical, 8).background(.bar)
            }
        }.interactiveDismissDisabled(model.busy)
    }

    private func activity(_ entry: DeviceTronAttempt) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(entry.state.rawValue).font(.headline)
            if !entry.state.outstanding {
                Text(entry.createdAt.formatted(date: .abbreviated, time: .shortened)).font(.caption)
            }
            Text("\(ExactAmount.display(entry.amount, decimals: entry.asset.decimals) ?? entry.amount)  \(entry.asset.label)")
                .font(.subheadline.monospacedDigit())
            AddressDetail(title: "Recipient", value: entry.recipient)
            if let fee = entry.fee, let display = ExactAmount.display(String(fee), decimals: 6) {
                Text("Fee · \(display) TRX").font(.caption)
            }
            if let url = URL(string: "https://tronscan.org/#/transaction/" + entry.id) {
                Link("Open in TRONSCAN", destination: url).frame(minHeight: 44)
            }
            if entry.state.outstanding {
                Button("Check status") { Task { await model.check() } }.frame(minHeight: 44).disabled(model.busy)
            }
        }
    }
}

private struct TronInputSheet: View {
    let title: String
    let prompt: String
    let secure: Bool
    let submit: (String) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var issue: String?
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Form {
                if secure {
                    SecureField(prompt, text: $text).textInputAutocapitalization(.never)
                        .autocorrectionDisabled().privacySensitive()
                    Text("Use your original wallet’s backup. Nora stores the derived TRON key in this iPhone’s protected Keychain.")
                        .font(.footnote)
                } else {
                    TextField(prompt, text: $text).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                if let issue { Text(issue).font(.footnote) }
                Button(busy ? "Working…" : secure ? "Import wallet" : "Add token") {
                    busy = true
                    Task {
                        defer { busy = false; if secure { text = "" } }
                        do { try await submit(text); dismiss() }
                        catch { issue = error.localizedDescription }
                    }
                }.disabled(text.isEmpty || busy)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(busy) } }
        }
        .interactiveDismissDisabled(busy)
    }
}
