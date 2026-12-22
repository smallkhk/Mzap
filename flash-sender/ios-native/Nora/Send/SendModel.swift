import Foundation
import Combine
import LocalAuthentication

@MainActor
final class SendModel: ObservableObject {
    @Published private(set) var assets: [Asset] = []
    @Published var selected: Asset? { didSet { selectAsset() } }
    @Published var recipient = "" { didSet { invalidateQuote() } }
    @Published var amount = "" { didSet { invalidateQuote() } }
    @Published private(set) var wallet: Wallet?
    @Published var quote: Quote?
    @Published var notice: String?
    @Published private(set) var readiness: FeeReadiness?
    @Published private(set) var readinessIssue: String?
    @Published private(set) var records: [Record] = []
    @Published private(set) var recipients: [SavedRecipient] = []
    @Published private(set) var busy = false
    @Published private(set) var unresolved: String?
    @Published private(set) var connected = false
    @Published private(set) var compatible = false
    @Published private(set) var endpoint: Endpoint?
    @Published private(set) var fixture = false
    private var api: (any TransferAPI)?
    private var balanceTask: Task<Void, Never>?
    private var walletGeneration = UUID()
    private var connectionGeneration = UUID()

    init(preview: Bool = false) {
        #if DEBUG
        if preview || ProcessInfo.processInfo.arguments.contains("--nora-fixture") || ProcessInfo.processInfo.arguments.contains("--nora-theme-fixture") {
            fixture = true
            api = FixtureAPI()
            return
        }
        #endif
        endpoint = Store.load(Endpoint.self, "nora.endpoint")
        if let endpoint, let key = Store.key(endpoint.namespace) {
            api = HTTPTransferAPI(endpoint: endpoint, key: key)
            unresolved = Store.attempt(endpoint.namespace)
            recipients = Store.load([SavedRecipient].self, scoped("recipients")) ?? []
        }
    }

    private func scoped(_ key: String) -> String {
        "nora.\(endpoint?.namespace.uuidString ?? "fixture").\(key)"
    }

    func connect(_ url: String, key: String) async throws {
        guard !busy, !key.isEmpty, !key.contains(where: \.isWhitespace) else {
            throw TransferError.authorization
        }
        let candidate = try Endpoint(url)
        let service = HTTPTransferAPI(endpoint: candidate, key: key)
        _ = try await service.version()
        guard !busy else { throw TransferError.ambiguous }
        try Store.saveKey(key, namespace: candidate.namespace)
        disconnect()
        endpoint = candidate
        Store.save(candidate, "nora.endpoint")
        api = service
        await refresh()
    }

    func disconnect() {
        guard !busy else { return }
        connectionGeneration = UUID()
        balanceTask?.cancel()
        if let endpoint { Store.removeKey(endpoint.namespace) }
        Store.clear("nora.endpoint")
        endpoint = nil
        api = nil
        connected = false
        compatible = false
        assets = []
        selected = nil
        records = []
        recipients = []
        unresolved = nil
        recipient = ""
        amount = ""
        notice = nil
    }

    func refresh(force: Bool = false) async {
        guard let api else { return }
        let generation = connectionGeneration
        let cached = fixture ? nil : Store.load(Catalog.self, scoped("catalog"))
        if assets.isEmpty, let cached { apply(cached) }
        do {
            let version = try await api.version()
            let catalog: Catalog
            if !force, let cached, cached.version == version { catalog = cached }
            else { catalog = try await api.catalog() }
            guard generation == connectionGeneration else { return }
            connected = true
            if !fixture { Store.save(catalog, scoped("catalog")) }
            apply(catalog)
            if wallet == nil { loadWallet() }
            await refreshHistory()
        } catch {
            guard generation == connectionGeneration else { return }
            connected = false
            compatible = false
            notice = TransferError.connection.localizedDescription
        }
    }

    private func apply(_ catalog: Catalog) {
        compatible = connected && catalog.signingMode == "custodial" && (!fixture || catalog.safeConfirmation == true)
        var seen = Set<String>()
        assets = catalog.assets.filter { (fixture || !$0.network.isTron) && $0.valid && seen.insert($0.identity).inserted }
        if let selected, selected == assets.first(where: { $0.identity == selected.identity }) { return }
        let remembered = fixture ? nil : Store.load(String.self, scoped("selection"))
        selected = assets.first(where: { $0.identity == remembered })
            ?? (fixture ? assets.first(where: { $0.network.isTron }) : nil)
        #if DEBUG
        if fixture, ProcessInfo.processInfo.arguments.contains("--nora-populated"), recipient.isEmpty {
            recipient = FixtureAPI.recipient
            amount = "12.5"
        }
        #endif
        if selected == nil, assets.count == 1 { notice = "Choose an asset to begin." }
    }

    private func invalidateQuote() {
        quote = nil
        readiness = nil
        readinessIssue = nil
    }

    private func selectAsset() {
        invalidateQuote()
        wallet = nil
        if let selected, !fixture { Store.save(selected.identity, scoped("selection")) }
        loadWallet()
    }

    private func loadWallet() {
        balanceTask?.cancel()
        walletGeneration = UUID()
        let generation = walletGeneration
        guard let api, let selected else { return }
        balanceTask = Task {
            do {
                let result = try await api.wallet(selected.id)
                guard !Task.isCancelled, generation == walletGeneration else { return }
                wallet = result
            } catch {
                guard !Task.isCancelled, generation == walletGeneration else { return }
                notice = "Wallet balance is unavailable. Refresh the connection."
            }
        }
    }

    var trimmedRecipient: String { recipient.trimmingCharacters(in: .whitespacesAndNewlines) }
    var includedRecipients: [SavedRecipient] {
        recipients.filter { $0.scope == recipientScope }
    }
    private var recipientScope: String? {
        selected.map { "\($0.network.environment)/\($0.network.key)" }
    }

    func remember(_ label: String) {
        let name = String(label.trimmingCharacters(in: .whitespacesAndNewlines).prefix(64))
        guard !name.isEmpty, let scope = recipientScope, selected?.network.accepts(trimmedRecipient) == true,
              !includedRecipients.contains(where: { $0.address == trimmedRecipient }) else { return }
        recipients.append(.init(id: UUID(), scope: scope, label: name, address: trimmedRecipient))
        persistRecipients()
    }

    func delete(_ id: UUID) {
        recipients.removeAll { $0.id == id }
        persistRecipients()
    }

    func clearRecipients() {
        recipients = []
        persistRecipients()
    }

    private func persistRecipients() {
        if endpoint != nil { Store.save(recipients, scoped("recipients")) }
    }

    var tokenMax: String? {
        guard compatible, let selected, !selected.isNative, selected.canSend != false,
              let wallet, let readiness, let native = wallet.native,
              let bound = ExactAmount.baseUnits(readiness.feeCapDisplay, decimals: native.decimals),
              ExactAmount.fits(bound, within: native.raw),
              let token = wallet.asset?.formatted, let limit = wallet.limit else { return nil }
        let caps = [token, limit.maxPerTx, limit.maxPerDay].compactMap {
            ExactAmount.baseUnits($0, decimals: selected.decimals)
        }
        guard caps.count == 3, let smallest = caps.min(by: {
            $0.count == $1.count ? $0 < $1 : $0.count < $1.count
        }) else { return nil }
        return ExactAmount.display(smallest, decimals: selected.decimals)
    }

    var canReview: Bool { eligibleDraft && readinessIssue == nil }

    private var eligibleDraft: Bool {
        guard compatible, !busy, unresolved == nil, let selected, selected.canSend != false,
              selected.network.accepts(trimmedRecipient), let wallet,
              let balance = wallet.asset, let limit = wallet.limit,
              let raw = ExactAmount.baseUnits(amount, decimals: selected.decimals),
              let max = ExactAmount.baseUnits(limit.maxPerTx, decimals: selected.decimals),
              let daily = ExactAmount.baseUnits(limit.maxPerDay, decimals: selected.decimals) else { return false }
        return ExactAmount.fits(raw, within: balance.raw) && ExactAmount.fits(raw, within: max) && ExactAmount.fits(raw, within: daily)
    }

    var readinessKey: String {
        [selected?.identity ?? "", trimmedRecipient, amount, String(compatible), String(wallet != nil)]
            .joined(separator: "|")
    }

    func checkReadiness() async {
        guard eligibleDraft, let api, let selected, selected.network.isTron, !selected.isNative else { return }
        let snapshot = readinessKey
        let draftRecipient = trimmedRecipient
        let draftAmount = amount
        readinessIssue = nil
        do {
            try await Task.sleep(for: .milliseconds(650))
            let result = try await api.readiness(assetID: selected.id, recipient: draftRecipient, amount: draftAmount)
            guard !Task.isCancelled, readinessKey == snapshot else { return }
            readiness = result
        } catch {
            guard !Task.isCancelled, readinessKey == snapshot else { return }
            readiness = nil
            readinessIssue = message(error)
        }
    }

    func review() async {
        guard canReview, let api, let asset = selected,
              let raw = ExactAmount.baseUnits(amount, decimals: asset.decimals) else { return }
        let draftRecipient = trimmedRecipient
        let draftAmount = amount
        busy = true
        notice = nil
        defer { busy = false }
        do {
            let fresh = try await api.wallet(asset.id)
            guard let source = fresh.address, fresh.custodial, fresh.limit != nil else { throw TransferError.limits }
            var proposed = try await api.prepare(assetID: asset.id, recipient: draftRecipient, amount: draftAmount)
            if !asset.network.isTron, proposed.expiresAt == nil {
                proposed.expiresAt = Date().addingTimeInterval(45)
            }
            guard selected == asset, trimmedRecipient == draftRecipient, amount == draftAmount else { return }
            guard proposed.binds(asset, sender: source, recipient: draftRecipient, raw: raw),
                  let expiry = proposed.expiresAt, expiry > Date() else { throw TransferError.quoteChanged }
            wallet = fresh
            quote = proposed
        } catch { notice = message(error) }
    }

    func send(_ approved: Quote) async {
        guard !busy, unresolved == nil, compatible, quote?.id == approved.id, (approved.network.isTestnet || !approved.network.isTron),
              let api, let expiry = approved.expiresAt, expiry > Date() else {
            notice = TransferError.quoteChanged.localizedDescription
            return
        }
        busy = true
        defer { busy = false }
        if !fixture {
            let context = LAContext()
            guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil),
                  (try? await context.evaluatePolicy(.deviceOwnerAuthentication,
                      localizedReason: "Confirm the reviewed backend transfer")) == true else { return }
        }
        guard quote?.id == approved.id, expiry > Date() else {
            notice = TransferError.quoteChanged.localizedDescription
            return
        }
        if let endpoint {
            do { try Store.reserveAttempt(approved.clientRef, namespace: endpoint.namespace) }
            catch {
                notice = "Unable to save this attempt on the device. Try again after checking device storage."
                return
            }
        }
        unresolved = approved.clientRef
        quote = nil
        do {
            let result = try await api.confirm(approved.clientRef)
            guard result.clientRef == approved.clientRef else { throw TransferError.ambiguous }
        } catch { notice = TransferError.ambiguous.localizedDescription }
        await refreshHistory()
    }

    func refreshHistory() async {
        guard let api else { return }
        let generation = connectionGeneration
        do {
            var result = try await api.history()
            if let unresolved, !result.contains(where: { $0.clientRef == unresolved }),
               let record = try? await api.status(unresolved), record.status != "QUOTED" {
                result.insert(record, at: 0)
            }
            guard generation == connectionGeneration else { return }
            records = result
            if let unresolved, let record = result.first(where: { $0.clientRef == unresolved }),
               record.verified || ["FAILED", "REJECTED"].contains(record.status) {
                self.unresolved = nil
                if let endpoint { Store.clearAttempt(endpoint.namespace) }
                notice = nil
            }
        } catch {
            guard generation == connectionGeneration else { return }
            if unresolved != nil { notice = TransferError.ambiguous.localizedDescription }
        }
    }

    func poll() async {
        for delay in [2, 4, 8, 16, 30, 60] {
            guard unresolved != nil, !Task.isCancelled else { return }
            do { try await Task.sleep(for: .seconds(delay)) }
            catch { return }
            await refreshHistory()
        }
    }

    func reuse(_ record: Record) {
        guard let asset = assets.first(where: { asset in
            asset.id == record.assetId && asset.contractAddress == record.contractAddress &&
            (record.network.map { $0.key == asset.network.key && $0.isTestnet == asset.network.isTestnet }
                ?? (record.chainId != nil && asset.network.chainId == record.chainId))
        }) else { return }
        selected = asset
        recipient = record.toAddress
        amount = record.amountDisplay
    }

    private func message(_ error: Error) -> String {
        (error as? TransferError ?? .connection).localizedDescription
    }
}
