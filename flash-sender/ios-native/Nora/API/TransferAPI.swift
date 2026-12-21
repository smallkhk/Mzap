import Foundation

struct Catalog: Codable {
    let version: Int
    let signingMode: String
    let assets: [Asset]
    let safeConfirmation: Bool?
}

struct Confirmation: Decodable {
    let id: String
    let clientRef: String
}

struct FeeReadiness: Decodable {
    let estimatedFeeDisplay: String
    let feeCapDisplay: String
}

protocol TransferAPI: Sendable {
    func version() async throws -> Int
    func catalog() async throws -> Catalog
    func wallet(_ assetID: String) async throws -> Wallet
    func readiness(assetID: String, recipient: String, amount: String) async throws -> FeeReadiness
    func prepare(assetID: String, recipient: String, amount: String) async throws -> Quote
    func confirm(_ reference: String) async throws -> Confirmation
    func status(_ reference: String) async throws -> Record
    func history() async throws -> [Record]
}

enum TransferError: LocalizedError {
    case feeFunds(missingSun: String?)
    case dailyLimit, inactiveRecipient, connection, unavailable, authorization, rateLimit, quoteChanged, recipient, funds, limits, ambiguous
    var errorDescription: String? {
        switch self {
        case .feeFunds(let missingSun):
            if let missingSun, missingSun.utf8.count <= 20,
               let trx = ExactAmount.display(missingSun, decimals: 6) {
                "The wallet needs \(trx) more TRX to cover the fee bound."
            } else {
                "The wallet has insufficient TRX to cover the fee bound."
            }
        case .dailyLimit: "Reduce the amount or wait for the daily limit to reset at 00:00 UTC."
        case .inactiveRecipient: "Use an activated Shasta recipient account."
        case .connection: "Check your connection and try again."
        case .unavailable: "This server has no compatible testnet transfer capability."
        case .authorization: "Check the installation credential and spending permissions."
        case .rateLimit: "The server is busy. Wait a moment and try again."
        case .quoteChanged: "The quote changed or expired. Review a new quote."
        case .recipient: "Enter a valid address for the selected network."
        case .funds: "The wallet balance or fee resources are insufficient."
        case .limits: "Check the wallet balance and installation spending limit."
        case .ambiguous: "Checking whether it was sent. Don’t send again yet."
        }
    }
}

struct Endpoint: Codable {
    let origin: URL
    let namespace: UUID

    init(_ value: String) throws {
        guard let parts = URLComponents(string: value), parts.scheme == "https",
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil, ["", "/"].contains(parts.path),
              let url = parts.url else { throw TransferError.connection }
        origin = url
        namespace = UUID()
    }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct HTTPTransferAPI: TransferAPI {
    let endpoint: Endpoint
    let key: String
    private static let session = URLSession(configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)
    private struct Version: Decodable { let version: Int }
    private struct Lookup: Decodable { let transaction: Record }
    private struct Ledger: Decodable { let transactions: [Record] }
    private struct Failure: Decodable {
        struct Code: Decodable {
            struct Details: Decodable { let missingSun: String? }
            let code: String
            let details: Details?
        }
        let error: Code
    }

    private func request<T: Decodable>(_ path: String, query: [URLQueryItem] = [],
                                        body: [String: String]? = nil, native: Bool = true) async throws -> T {
        guard var parts = URLComponents(url: endpoint.origin, resolvingAgainstBaseURL: false) else {
            throw TransferError.connection
        }
        parts.path = "/api/" + path
        parts.queryItems = query.isEmpty ? nil : query
        guard let url = parts.url else { throw TransferError.connection }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue(key, forHTTPHeaderField: "X-API-Key")
        if native { request.setValue("2", forHTTPHeaderField: "X-Nora-Contract") }
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        let (data, response) = try await Self.session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw TransferError.connection }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let value = try decoder.singleValueContainer().decode(String.self)
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = formatter.date(from: value) { return date }
            formatter.formatOptions = [.withInternetDateTime]
            guard let date = formatter.date(from: value) else { throw TransferError.connection }
            return date
        }
        guard (200..<300).contains(http.statusCode) else {
            switch http.statusCode {
            case 401, 403: throw TransferError.authorization
            case 429: throw TransferError.rateLimit
            default: break
            }
            let failure = (try? decoder.decode(Failure.self, from: data))?.error
            switch failure?.code {
            case "QUOTE_EXPIRED", "CONFIG_DRIFT": throw TransferError.quoteChanged
            case "INSUFFICIENT_TRX": throw TransferError.feeFunds(missingSun: failure?.details?.missingSun)
            case "INSUFFICIENT_GAS", "INSUFFICIENT_BALANCE": throw TransferError.funds
            case "SPENDING_LIMIT", "AMOUNT_LIMIT": throw TransferError.dailyLimit
            case "RECIPIENT_INACTIVE": throw TransferError.inactiveRecipient
            case "INVALID_ADDRESS": throw TransferError.recipient
            default: throw TransferError.connection
            }
        }
        return try decoder.decode(T.self, from: data)
    }

    func version() async throws -> Int {
        let result: Version = try await request("config/version")
        return result.version
    }
    func catalog() async throws -> Catalog { try await request("config") }
    func wallet(_ assetID: String) async throws -> Wallet {
        try await request("wallet", query: [.init(name: "assetId", value: assetID)])
    }
    func readiness(assetID: String, recipient: String, amount: String) async throws -> FeeReadiness {
        try await request("send/readiness", body: ["assetId": assetID, "recipient": recipient, "amount": amount])
    }
    func prepare(assetID: String, recipient: String, amount: String) async throws -> Quote {
        try await request("send/prepare", body: ["assetId": assetID, "recipient": recipient, "amount": amount])
    }
    func confirm(_ reference: String) async throws -> Confirmation {
        try await request("send/confirm", body: ["clientRef": reference])
    }
    func status(_ reference: String) async throws -> Record {
        guard UUID(uuidString: reference) != nil else { throw TransferError.ambiguous }
        let response: Lookup = try await request("transactions/" + reference)
        return response.transaction
    }
    func history() async throws -> [Record] {
        let result: Ledger = try await request("transactions", query: [.init(name: "limit", value: "100")])
        let legacy: Ledger? = try? await request("transactions", query: [.init(name: "limit", value: "100")], native: false)
        return (result.transactions + (legacy?.transactions ?? [])).sorted { $0.submittedAt > $1.submittedAt }
    }
}
