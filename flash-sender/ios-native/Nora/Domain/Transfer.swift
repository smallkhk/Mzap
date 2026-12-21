import Foundation

struct Network: Codable, Equatable {
    let key: String
    let name: String
    let chainId: Int?
    let isTestnet: Bool
    let family: String?
    var isTron: Bool { family == "TRON" }
    var environment: String { isTestnet ? "TESTNET" : "MAINNET" }

    func accepts(_ address: String) -> Bool {
        let pattern = isTron ? "^T[1-9A-HJ-NP-Za-km-z]{33}$" : "^0x[0-9a-fA-F]{40}$"
        return address.range(of: pattern, options: .regularExpression)?.lowerBound == address.startIndex
            && !address.contains(where: \.isWhitespace)
    }

    func matches(_ first: String, _ second: String) -> Bool {
        isTron ? first == second : first.lowercased() == second.lowercased()
    }
}

struct Asset: Codable, Equatable, Identifiable {
    let id: String
    let name: String
    let symbol: String
    let network: Network
    let contractAddress: String?
    let decimals: Int
    let isNative: Bool
    let enabled: Bool
    var canSend: Bool? = nil
    var identity: String {
        let contract = contractAddress ?? "native"
        return [network.environment, network.key, network.isTron ? contract : contract.lowercased()].joined(separator: "/")
    }
    var kind: String { isNative ? "Native" : network.isTron ? "TRC-20" : "Token" }
    var valid: Bool {
        enabled && (0...36).contains(decimals)
            && (isNative ? contractAddress == nil : contractAddress.map(network.accepts) == true)
    }
}

enum ExactAmount {
    static func baseUnits(_ amount: String, decimals: Int) -> String? {
        guard (0...36).contains(decimals), amount.utf8.count <= 80,
              amount.range(of: #"\A[0-9]+(?:\.[0-9]+)?\z"#, options: .regularExpression) != nil else { return nil }
        let parts = amount.split(separator: ".")
        let fraction = parts.count == 2 ? String(parts[1]) : ""
        guard fraction.count <= decimals else { return nil }
        let digits = String(parts[0]) + fraction + String(repeating: "0", count: decimals - fraction.count)
        let trimmed = digits.drop(while: { $0 == "0" })
        return trimmed.isEmpty ? nil : String(trimmed)
    }

    static func display(_ raw: String, decimals: Int) -> String? {
        guard (0...36).contains(decimals), raw.range(of: #"\A[0-9]+\z"#, options: .regularExpression) != nil else {
            return nil
        }
        guard decimals > 0 else { return raw }
        let padded = String(repeating: "0", count: max(0, decimals + 1 - raw.count)) + raw
        let whole = padded.dropLast(decimals)
        let fractional = String(padded.suffix(decimals).reversed().drop(while: { $0 == "0" }).reversed())
        return fractional.isEmpty ? String(whole) : "\(whole).\(fractional)"
    }

    static func fits(_ raw: String, within ceiling: String) -> Bool {
        guard ceiling.range(of: #"\A[0-9]+\z"#, options: .regularExpression) != nil else { return false }
        let limit = ceiling.drop(while: { $0 == "0" })
        return raw.count == limit.count ? raw <= String(limit) : raw.count < limit.count
    }
}

struct Wallet: Codable {
    struct Balance: Codable {
        let raw: String
        let formatted: String
        let symbol: String
        let decimals: Int
    }
    struct Limit: Codable {
        let maxPerTx: String
        let maxPerDay: String
    }
    let custodial: Bool
    let address: String?
    let asset: Balance?
    let native: Balance?
    let limit: Limit?
}

struct Quote: Codable, Identifiable {
    let clientRef: String
    var id: String { clientRef }
    let assetId: String
    let symbol: String
    let decimals: Int
    let isNative: Bool
    let contractAddress: String?
    let network: Network
    let from: String
    let to: String
    let amountRaw: String
    let amountDisplay: String
    let estimatedFeeDisplay: String
    let nativeSymbol: String
    let warnings: [String]
    var expiresAt: Date?
    let feeCapDisplay: String?
    var contractFeeCapDisplay: String? = nil
    let energy: String?
    let bandwidth: String?

    func binds(_ asset: Asset, sender: String, recipient: String, raw: String) -> Bool {
        assetId == asset.id && network.key == asset.network.key
            && network.chainId == asset.network.chainId && network.isTestnet == asset.network.isTestnet
            && network.isTron == asset.network.isTron && symbol == asset.symbol
            && isNative == asset.isNative && contractAddress == asset.contractAddress && decimals == asset.decimals
            && network.matches(from, sender) && network.matches(to, recipient)
            && amountRaw == raw && ExactAmount.baseUnits(amountDisplay, decimals: decimals) == raw
    }
}

struct Record: Codable, Identifiable {
    let id: String
    let clientRef: String
    let txHash: String?
    let chainId: Int?
    let network: Network?
    let status: String
    let assetId: String
    let symbol: String
    let contractAddress: String?
    let fromAddress: String
    let toAddress: String
    let amountDisplay: String
    let feeRaw: String?
    let submittedAt: Date
    let confirmedAt: Date?
    let explorerUrl: URL?
    let chainVerified: Bool?

    var verified: Bool {
        status == "CONFIRMED" && chainVerified == true && txHash != nil && confirmedAt != nil
    }

    var label: String {
        switch status {
        case "CONFIRMED": verified ? "Confirmed" : "Confirmation reported"
        case "PENDING": "Submitted · Awaiting confirmation"
        case "VERIFYING": "Checking the solidified transfer details"
        case "FAILED": "Execution failed"
        case "REJECTED": "Transfer rejected"
        default: "Checking whether it was sent. Don’t send again yet."
        }
    }
}
