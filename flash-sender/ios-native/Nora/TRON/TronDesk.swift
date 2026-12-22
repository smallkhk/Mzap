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
                            AddressDetail(title: "Token contract", value: contract)
                        }
                    }
                    Button("Add token by contract", systemImage: "plus") { addToken = true }
                        .disabled(model.busy)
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
