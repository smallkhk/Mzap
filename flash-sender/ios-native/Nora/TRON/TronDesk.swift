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
    @Published private(set) var checkingStatus = false
    private let service = TronNode()
    private(set) var fixture = false
    private var ledgerIssue = false

    init() {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--nora-theme-fixture") {
            fixture = true
            address = FixtureAPI.sender
            tokens = []
            recipient = FixtureAPI.recipient
            amount = "25.00"
            balance = "184.62"
            return
        }
        #endif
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
    var unacknowledged: DeviceTronAttempt? { attempts.first { $0.sender == address && $0.state.blocksNewSend } }
    var validDraft: Bool { address != nil && rawAmount != nil && (try? TronNode.addressBytes(trimmedRecipient)) != nil }
    var canReview: Bool { validDraft && !busy && unacknowledged == nil && !ledgerIssue }
    private var trimmedRecipient: String { recipient.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var rawAmount: UInt64? {
        ExactAmount.baseUnits(amount, decimals: asset.decimals).flatMap(UInt64.init)
    }

    private func draftChanged() { quote = nil }

    func importWallet(_ secret: String) throws {
        guard !fixture, address == nil, !busy else { throw LocalTronError.wrongWallet }
        let imported = try DeviceTronKey.install(secret)
        Store.save(imported, "nora.tron.address")
        address = imported
        issue = nil
    }

    func disconnect() {
        guard !fixture, !busy, pending == nil, let address else { return }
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
        guard !fixture, let address, !busy else { throw LocalTronError.wrongWallet }
        busy = true
        defer { busy = false }
        let token = try await service.token(input.trimmingCharacters(in: .whitespacesAndNewlines), owner: address)
        if let index = tokens.firstIndex(where: { $0.id == token.id }) { tokens[index] = token }
        else { tokens.append(token) }
        Store.save(tokens, "nora.tron.tokens")
        asset = token
    }

    func refresh() async {
        guard !fixture, let address else { return }
        let selected = asset
        balance = nil
        guard let result = try? await service.balances(selected, owner: address),
              self.address == address, asset == selected, !Task.isCancelled else { return }
        balance = ExactAmount.display(String(result.token), decimals: selected.decimals)
        if let contract = selected.contract, selected.name == nil,
           let updated = try? await service.token(contract, owner: address),
           self.address == address, asset == selected, updated.decimals == selected.decimals,
           let index = tokens.firstIndex(where: { $0.id == selected.id }), updated != selected {
            tokens[index] = updated
            Store.save(tokens, "nora.tron.tokens")
            asset = updated
        }
    }

    func useMaximum() async {
        guard let available = balance, let maximum = ExactAmount.baseUnits(available, decimals: asset.decimals).flatMap(UInt64.init),
              let address, !busy, unacknowledged == nil else { return }
        if fixture {
            amount = asset.contract == nil ? "184.17" : available
            return
        }
        let selected = asset
        let target = trimmedRecipient
        let previousAmount = amount
        busy = true
        issue = nil
        defer { busy = false }
        do {
            let probe = try await service.quote(sender: address, recipient: target, asset: selected,
                                                raw: selected.contract == nil ? 1 : maximum)
            let reserve = selected.contract == nil ? probe.reserve : 0
            guard maximum > reserve else { throw TransferError.funds }
            let value = maximum - reserve
            if selected.contract == nil {
                _ = try await service.quote(sender: address, recipient: target, asset: selected, raw: value)
            }
            guard self.address == address, asset == selected, trimmedRecipient == target, amount == previousAmount else { return }
            if let display = ExactAmount.display(String(value), decimals: selected.decimals) { amount = display }
        } catch { issue = error.localizedDescription }
    }

    func review() async {
        guard canReview, let address, let rawAmount else { return }
        if fixture {
            quote = DeviceTronQuote(sender: address, recipient: trimmedRecipient, asset: asset, raw: rawAmount,
                                    energy: 0, energyCap: 0, reserve: 450_000, expires: Date().addingTimeInterval(120))
            return
        }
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
        guard !fixture, quote?.id == approved.id, !busy, unacknowledged == nil, !ledgerIssue, address == approved.sender else { return }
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
            do {
                _ = try await service.broadcast(id: result.id, payload: result.payload)
                var changed = attempts
                changed[0].state = .pending
                try persist(changed)
            } catch {
                if let rejected = error as? LocalTronError, case .rejected = rejected {
                    var changed = attempts
                    changed[0].state = .failed
                    try persist(changed)
                    issue = rejected.localizedDescription
                } else {
                    issue = "Submission needs verification. Check the original transaction in History."
                }
            }
        } catch {
            quote = nil
            issue = error.localizedDescription
        }
    }

    func check(id: String? = nil) async {
        let candidate = id.flatMap { id in attempts.first { $0.id == id && $0.sender == address && $0.state.outstanding } }
            ?? unacknowledged ?? pending
        guard !fixture, !checkingStatus, let pending = candidate else { return }
        checkingStatus = true
        defer { checkingStatus = false }
        do {
            let updated = try await service.reconcile(pending)
            try persist(attempts.map { $0.id == updated.id ? updated : $0 })
        } catch { issue = error.localizedDescription }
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

struct TronWalletSettings: View {
    @ObservedObject var model: DeviceTronModel
    @State private var importWallet = false
    @State private var addToken = false
    @State private var removeWallet = false
    @State private var apiKey = ""
    @State private var fallbackEndpoint = ""
    @AppStorage(TronNode.preferChainstackKey) private var preferChainstack = false
    @State private var hasFallback = Store.key(TronNode.fallbackSlot) != nil
    @State private var keyIssue: String?
    @State private var hasAPIKey = Store.key(TronNode.providerKeySlot) != nil

    var body: some View {
        Form {
            Section("TRON Mainnet") {
                if let address = model.address {
                    AddressDetail(title: "On this iPhone", value: address)
                    Button("Copy address", systemImage: "document.on.document") {
                        UIPasteboard.general.string = address
                    }
                    Button("Remove local wallet", role: .destructive) { removeWallet = true }
                        .disabled(model.busy || model.pending != nil)
                } else {
                    Button("Import TRON wallet", systemImage: "wallet.bifold") { importWallet = true }
                }
            }
            if model.address != nil {
                Section("TRC‑20 tokens") {
                    ForEach(model.tokens) { token in
                        if let contract = token.contract {
                            AddressDetail(title: token.name.map { "\($0) · Unverified" } ?? "Token contract", value: contract)
                        }
                    }
                    Button("Add token by contract", systemImage: "plus") { addToken = true }
                        .disabled(model.busy)
                }
            }
            if !model.fixture {
                Section("TRON network connection") {
                    SecureField(hasAPIKey ? "API key saved" : "TronGrid API key", text: $apiKey)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Save API key") {
                        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !key.isEmpty, key.utf8.count <= 256, !key.contains(where: \.isWhitespace) else {
                            keyIssue = "Enter the API key without spaces."
                            return
                        }
                        do {
                            try Store.replaceKey(key, namespace: TronNode.providerKeySlot)
                            apiKey = ""
                            hasAPIKey = true
                            keyIssue = nil
                            Task { await model.refresh() }
                        } catch { keyIssue = LocalTronError.keychain.localizedDescription }
                    }.disabled(apiKey.isEmpty)
                    if hasAPIKey {
                        Button("Remove API key", role: .destructive) {
                            Store.removeKey(TronNode.providerKeySlot)
                            hasAPIKey = false
                        }
                    }
                    SecureField(hasFallback ? "Chainstack fallback saved" : "Chainstack Mainnet HTTPS endpoint",
                                text: $fallbackEndpoint)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Save Chainstack endpoint") {
                        let endpoint = fallbackEndpoint.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard TronNode.chainstackURL(endpoint) != nil else {
                            keyIssue = "Enter a Chainstack HTTPS endpoint from your dashboard."
                            return
                        }
                        do {
                            try Store.replaceKey(endpoint, namespace: TronNode.fallbackSlot)
                            fallbackEndpoint = ""
                            hasFallback = true
                            keyIssue = nil
                        } catch { keyIssue = LocalTronError.keychain.localizedDescription }
                    }.disabled(fallbackEndpoint.isEmpty)
                    if hasFallback {
                        Toggle("Use Chainstack as primary node", isOn: $preferChainstack)
                        Button("Remove Chainstack endpoint", role: .destructive) {
                            Store.removeKey(TronNode.fallbackSlot)
                            hasFallback = false
                            preferChainstack = false
                        }
                    }
                    if let keyIssue { Text(keyIssue).font(.footnote) }
                }
            }
            if let issue = model.issue {
                Text(issue).font(.footnote)
            }
        }
        .navigationTitle("TRON Wallet")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $importWallet) {
            TronInputSheet(title: "Import TRON wallet", prompt: "Private key or 12 recovery words", secure: true) {
                try model.importWallet($0)
            }
        }
        .sheet(isPresented: $addToken) {
            TronInputSheet(title: "Add TRC‑20 token", prompt: "TRC‑20 contract address", secure: false) {
                try await model.addToken($0)
            }
        }
        .confirmationDialog("Remove the local wallet?", isPresented: $removeWallet, titleVisibility: .visible) {
            Button("Remove wallet", role: .destructive) { model.disconnect() }
        } message: {
            Text("You will need the original private key or recovery phrase to import it again.")
        }
    }
}
