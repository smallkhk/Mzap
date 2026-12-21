#if DEBUG
import Foundation

actor FixtureAPI: TransferAPI {
    static let recipient = "TNPeeaaFB7K9cmo4uQpcU32zGK8G1NYqeL"
    static let sender = "TBXSw8fM4jpQkGc6zZjsVABFpVN7UvXPdV"
    static let tron = Network(key: "tron-shasta", name: "TRON · Shasta", chainId: nil, isTestnet: true, family: "TRON")
    static let evm = Network(key: "sepolia", name: "Ethereum · Sepolia", chainId: 11155111, isTestnet: true, family: "EVM")
    static let token = Asset(id: "nora-shasta-test", name: "Shasta test token", symbol: "TST",
                             network: tron, contractAddress: "TEdvoHEatmDKvTh3o9vBRB9Vdtbhn4QFhy",
                             decimals: 6, isNative: false, enabled: true)
    static let trx = Asset(id: "trx-shasta", name: "Test TRX", symbol: "TRX", network: tron,
                           contractAddress: nil, decimals: 6, isNative: true, enabled: true)
    static let eth = Asset(id: "eth-sepolia", name: "Sepolia Ether", symbol: "ETH", network: evm,
                           contractAddress: nil, decimals: 18, isNative: true, enabled: true)
    private let endsInFailure = ProcessInfo.processInfo.arguments.contains("--nora-fixture-failed")
    private var prepared: Quote?
    private var attempts: [Record] = []
    private var reads = 0

    func version() -> Int { 1 }
    func catalog() -> Catalog {
        Catalog(version: 1, signingMode: "custodial", assets: [Self.token, Self.trx, Self.eth], safeConfirmation: true)
    }
    func wallet(_ assetID: String) -> Wallet {
        let asset = [Self.token, Self.trx, Self.eth].first { $0.id == assetID } ?? Self.token
        let native = asset.network.isTron ? Self.trx : Self.eth
        return Wallet(custodial: true,
                      address: asset.network.isTron ? Self.sender : "0x1111111111111111111111111111111111111111",
                      asset: .init(raw: "2400" + String(repeating: "0", count: asset.decimals),
                                   formatted: "2400", symbol: asset.symbol, decimals: asset.decimals),
                      native: .init(raw: "420" + String(repeating: "0", count: native.decimals),
                                    formatted: "420", symbol: native.symbol, decimals: native.decimals),
                      limit: .init(maxPerTx: "500", maxPerDay: "1500"))
    }
    func readiness(assetID: String, recipient: String, amount: String) -> FeeReadiness {
        FeeReadiness(estimatedFeeDisplay: "2.14", feeCapDisplay: "5")
    }
    func prepare(assetID: String, recipient: String, amount: String) throws -> Quote {
        guard let asset = [Self.token, Self.trx, Self.eth].first(where: { $0.id == assetID }),
              let raw = ExactAmount.baseUnits(amount, decimals: asset.decimals),
              let from = wallet(assetID).address else { throw TransferError.quoteChanged }
        let quote = Quote(clientRef: UUID().uuidString, assetId: asset.id, symbol: asset.symbol,
                          decimals: asset.decimals, isNative: asset.isNative, contractAddress: asset.contractAddress,
                          network: asset.network, from: from, to: recipient, amountRaw: raw, amountDisplay: amount,
                          estimatedFeeDisplay: "2.14", nativeSymbol: asset.network.isTron ? "TRX" : "ETH",
                          warnings: [], expiresAt: Date().addingTimeInterval(120), feeCapDisplay: "5",
                          energy: asset.isNative ? nil : "31,895", bandwidth: "345")
        prepared = quote
        return quote
    }
    func confirm(_ reference: String) throws -> Confirmation {
        if let existing = attempts.first(where: { $0.clientRef == reference }) {
            return Confirmation(id: existing.id, clientRef: reference)
        }
        guard let quote = prepared, quote.clientRef == reference else { throw TransferError.quoteChanged }
        let entry = record(quote, status: "PENDING")
        attempts.append(entry)
        reads = 0
        return Confirmation(id: entry.id, clientRef: reference)
    }
    func status(_ reference: String) throws -> Record {
        guard let record = attempts.first(where: { $0.clientRef == reference }) else { throw TransferError.ambiguous }
        return record
    }
    func history() -> [Record] {
        reads += 1
        if reads >= 3, let quote = prepared,
           let index = attempts.firstIndex(where: { $0.clientRef == quote.clientRef }) {
            attempts[index] = record(quote, status: endsInFailure ? "FAILED" : "CONFIRMED")
        }
        return Array(attempts.reversed())
    }
    private func record(_ quote: Quote, status: String) -> Record {
        Record(id: quote.id, clientRef: quote.clientRef, txHash: String(repeating: "f", count: 64),
               chainId: quote.network.chainId, network: quote.network, status: status, assetId: quote.assetId,
               symbol: quote.symbol, contractAddress: quote.contractAddress, fromAddress: quote.from,
               toAddress: quote.to, amountDisplay: quote.amountDisplay,
               feeRaw: status == "PENDING" ? nil : "2140000", submittedAt: Date(),
               confirmedAt: status == "CONFIRMED" ? Date() : nil, explorerUrl: nil, chainVerified: status == "CONFIRMED")
    }
}
#endif
