import Foundation
import WalletCore

actor TronNode {
    private typealias JSON = [String: Any]
    private let session = URLSession(configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)
    private let origin = URL(string: "https://api.trongrid.io")!
    private var reads: [String: Task<JSON, Error>] = [:]
    private var cachedParameters: (Date, JSON)?
    private var verifiedFallback: (URL, Date)?
    private let maxFee: UInt64 = 100_000_000

    private func call(_ path: String, _ values: JSON = [:]) async throws -> JSON {
        let payload = try JSONSerialization.data(withJSONObject: values, options: [.sortedKeys])
        let requestID = path + "|" + payload.base64EncodedString()
        if let existing = reads[requestID] { return try await existing.value }
        let request = Task { try await self.retryRead(path, payload) }
        reads[requestID] = request
        defer { reads.removeValue(forKey: requestID) }
        return try await request.value
    }

    private func retryRead(_ path: String, _ payload: Data) async throws -> JSON {
        if let preferred = preferredChainstack(),
           let result = try? await verifiedRead(path, payload, endpoint: preferred) { return result }
        do {
            for retry in 0...2 {
                do { return try await post(path, payload) }
                catch LocalTronError.rateLimit where retry < 2 {
                    try await Task.sleep(for: .milliseconds(retry == 0 ? 400 : 900))
                } catch LocalTronError.provider where retry < 1 {
                    try await Task.sleep(for: .milliseconds(400))
                } catch let error as URLError where retry < 1 &&
                    [URLError.timedOut, .networkConnectionLost, .cannotConnectToHost].contains(error.code) {
                    try await Task.sleep(for: .milliseconds(400))
                }
            }
            throw LocalTronError.rateLimit
        } catch {
            if let failure = error as? LocalTronError, case .credential = failure { throw error }
            if preferredChainstack() == nil, let configured = Store.key(Self.fallbackSlot), let endpoint = Self.chainstackURL(configured),
               let fallback = try? await verifiedRead(path, payload, endpoint: endpoint) { return fallback }
            if let failure = error as? LocalTronError {
                if case .provider = failure { throw LocalTronError.readFailed(Self.step(for: path)) }
                throw failure
            }
            if error is URLError { throw LocalTronError.readFailed(Self.step(for: path)) }
            throw error
        }
    }

    private static func step(for path: String) -> String {
        switch path {
        case "wallet/getaccount": "the wallet account"
        case "wallet/getaccountresource": "available Energy or Bandwidth"
        case "wallet/getchainparameters": "current network fees"
        case "wallet/triggerconstantcontract": "contract metadata, balance, or simulation"
        case "wallet/estimateenergy": "the contract Energy estimate"
        case "wallet/getnowblock": "the current block needed for signing"
        default: "the transaction or receipt"
        }
    }

    static let fallbackSlot = UUID(uuidString: "250D122D-C8B1-40D7-91BB-D707DC1BBB18")!
    static func chainstackURL(_ text: String) -> URL? {
        guard let parsed = URLComponents(string: text), parsed.scheme == "https",
              let host = parsed.host?.lowercased(), (host.hasSuffix(".chainstack.com") || host.hasSuffix(".p2pify.com")),
              parsed.port == nil || parsed.port == 443, parsed.user == nil, parsed.password == nil,
              parsed.fragment == nil, parsed.query == nil else { return nil }
        return parsed.url
    }

    static let preferChainstackKey = "nora.tron.preferChainstack"

    private func preferredChainstack() -> URL? {
        guard UserDefaults.standard.bool(forKey: Self.preferChainstackKey),
              let configured = Store.key(Self.fallbackSlot) else { return nil }
        return Self.chainstackURL(configured)
    }

    private func verifyMainnet(_ endpoint: URL) async throws {
        if verifiedFallback?.0 != endpoint || Date().timeIntervalSince(verifiedFallback?.1 ?? .distantPast) > 600 {
            let genesis = try await post("wallet/getblockbynum", Data("{\"num\":0}".utf8), at: endpoint)
            guard genesis["blockID"] as? String == "00000000000000001ebf88508a03865c71d452e25f4d51194196a1d22b6653dc" else {
                throw LocalTronError.provider
            }
            verifiedFallback = (endpoint, Date())
        }
    }

    private func verifiedRead(_ path: String, _ payload: Data, endpoint: URL) async throws -> JSON {
        try await verifyMainnet(endpoint)
        return try await post(path, payload, at: endpoint)
    }

    private func post(_ path: String, _ payload: Data, at alternate: URL? = nil) async throws -> JSON {
        var request = URLRequest(url: (alternate ?? origin).appendingPathComponent(path), timeoutInterval: 12)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if alternate == nil, let key = Store.key(Self.providerKeySlot) {
            request.setValue(key, forHTTPHeaderField: "TRON-PRO-API-KEY")
        }
        request.httpBody = payload
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw LocalTronError.provider }
        if [401, 403].contains(response.statusCode) {
            throw Store.key(Self.providerKeySlot) == nil ? LocalTronError.rateLimit : LocalTronError.credential
        }
        if response.statusCode == 429 { throw LocalTronError.rateLimit }
        guard (200..<300).contains(response.statusCode),
              let object = try JSONSerialization.jsonObject(with: data) as? JSON,
              object["Error"] == nil, object["error"] == nil else { throw LocalTronError.provider }
        return object
    }

    static let providerKeySlot = UUID(uuidString: "CB2D66C0-F4C4-4E09-8E42-E60BB3186938")!

    private func parameters() async throws -> JSON {
        if let (timestamp, value) = cachedParameters, Date().timeIntervalSince(timestamp) < 60 {
            return value
        }
        let result = try await call("wallet/getchainparameters")
        cachedParameters = (Date(), result)
        return result
    }

    static func metadataText(_ hex: String) -> String? {
        guard let data = Data(tronHex: hex), data.count >= 32 else { return nil }
        let bytes: Data
        if data.count == 32 {
            bytes = Data(data.prefix(while: { $0 != 0 }))
        } else {
            guard UInt64(Data(data.prefix(32)).tronHex, radix: 16) == 32,
                  let count = UInt64(Data(data.dropFirst(32).prefix(32)).tronHex, radix: 16),
                  count > 0, count <= 96, data.count >= 64 + Int(count) else { return nil }
            bytes = Data(data.dropFirst(64).prefix(Int(count)))
        }
        guard let value = String(data: bytes, encoding: .utf8), !value.isEmpty,
              !value.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0) || [0x202A, 0x202B, 0x202D, 0x202E, 0x2066, 0x2067, 0x2068, 0x2069].contains($0.value)
              }) else { return nil }
        return value
    }

    static func acceptsBroadcast(_ accepted: Bool, returnedID: String?, originalID: String) -> Bool {
        accepted && (returnedID == nil || returnedID?.lowercased() == originalID.lowercased())
    }

    static func expectedBurn(energy: UInt64, availableEnergy: UInt64, energyPrice: UInt64,
                             bandwidth: UInt64, availableBandwidth: UInt64, bytePrice: UInt64) -> UInt64 {
        let missing = energy > availableEnergy ? energy - availableEnergy : 0
        return missing * energyPrice + (availableBandwidth < bandwidth ? bandwidth * bytePrice : 0)
    }

    private func metadata(_ contract: String, _ owner: String, _ method: String) async throws -> String? {
        let response = try await call("wallet/triggerconstantcontract", arguments(contract, owner, method, ""))
        guard (response["result"] as? JSON)?["result"] as? Bool == true,
              let value = (response["constant_result"] as? [String])?.first else { return nil }
        return Self.metadataText(value)
    }

    static func addressBytes(_ value: String) throws -> Data {
        guard CoinType.tron.validate(address: value), let data = Base58.decode(string: value),
              data.count == 21, data.first == 0x41 else { throw TransferError.recipient }
        return data
    }

    private func integer(_ value: Any?) throws -> UInt64 {
        let text: String
        if let string = value as? String { text = string }
        else if let number = value as? NSNumber { text = number.stringValue }
        else { throw LocalTronError.provider }
        guard let result = UInt64(text) else { throw LocalTronError.provider }
        return result
    }

    private func target(_ value: String) throws -> JSON {
        ["address": try Self.addressBytes(value).tronHex, "visible": false]
    }

    private func abiAddress(_ address: String) throws -> String {
        String(repeating: "0", count: 24) + (try Self.addressBytes(address)).dropFirst().map {
            String(format: "%02x", $0)
        }.joined()
    }

    private func word(_ value: UInt64) -> String {
        let hex = String(value, radix: 16)
        return String(repeating: "0", count: 64 - hex.count) + hex
    }

    private func arguments(_ contract: String, _ owner: String, _ selector: String, _ parameters: String) throws -> JSON {
        ["contract_address": try Self.addressBytes(contract).tronHex,
         "owner_address": try Self.addressBytes(owner).tronHex,
         "function_selector": selector, "parameter": parameters, "visible": false]
    }

    private func simulate(_ contract: String, _ owner: String, _ selector: String,
                          _ parameters: String = "") async throws -> (value: UInt64, energy: UInt64?) {
        let object = try await call("wallet/triggerconstantcontract", arguments(contract, owner, selector, parameters))
        guard (object["result"] as? JSON)?["result"] as? Bool == true,
              let value = (object["constant_result"] as? [String])?.first, value.count == 64,
              let raw = UInt64(value, radix: 16) else { throw LocalTronError.invalidToken }
        return (raw, try? integer(object["energy_used"]))
    }

    private func constant(_ contract: String, _ owner: String, _ selector: String, _ parameters: String = "") async throws -> UInt64 {
        try await simulate(contract, owner, selector, parameters).value
    }

    func token(_ input: String, owner: String) async throws -> DeviceTronAsset {
        let normalized: Data
        if input.count == 42, let prefix = Data(tronHex: input), prefix.count == 21, prefix.first == 0x41 {
            normalized = prefix
        } else {
            guard let address = try? Self.addressBytes(input) else { throw LocalTronError.invalidToken }
            normalized = address
        }
        let contract = Base58.encode(data: normalized)
        let decimals = try await constant(contract, owner, "decimals()")
        guard decimals <= 36 else { throw LocalTronError.invalidToken }
        _ = try await constant(contract, owner, "balanceOf(address)", abiAddress(owner))
        let name = try await metadata(contract, owner, "name()")
        let symbol = try await metadata(contract, owner, "symbol()")
        return DeviceTronAsset(contract: contract, decimals: Int(decimals), name: name, symbol: symbol)
    }

    func balances(_ asset: DeviceTronAsset, owner: String) async throws -> (token: UInt64, native: UInt64) {
        let wallet = try await call("wallet/getaccount", target(owner))
        guard wallet["address"] != nil else { throw LocalTronError.activation }
        if let contract = asset.contract {
            let balance = try await constant(contract, owner, "balanceOf(address)", abiAddress(owner))
            return (balance, try integer(wallet["balance"] ?? 0))
        }
        let balance = try integer(wallet["balance"] ?? 0)
        return (balance, balance)
    }

    func quote(sender: String, recipient: String, asset: DeviceTronAsset, raw: UInt64) async throws -> DeviceTronQuote {
        guard raw > 0, raw <= UInt64(Int64.max), sender != recipient else { throw TransferError.recipient }
        let to = try target(recipient)
        let parameters = try await parameters()
        let balances = try await balances(asset, owner: sender)
        let resources = try await call("wallet/getaccountresource", target(sender))
        func price(_ key: String) throws -> UInt64 {
            let values = parameters["chainParameter"] as? [JSON]
            let value = try integer(values?.first(where: { $0["key"] as? String == key })?["value"])
            guard value > 0, value <= maxFee else { throw LocalTronError.provider }
            return value
        }

        func remaining(_ limit: String, _ used: String) throws -> UInt64 {
            let total = try integer(resources[limit] ?? 0)
            let spent = try integer(resources[used] ?? 0)
            return total > spent ? total - spent : 0
        }
        let bytePrice = try price("getTransactionFee")
        var bandwidth: UInt64 = 320
        var energy: UInt64 = 0
        var energyCap: UInt64 = 0
        var expected: UInt64 = 0
        var activation: UInt64 = 0
        var activationBandwidth: UInt64 = 0
        var energyPrice: UInt64 = 0
        var availableEnergy: UInt64 = 0
        if let contract = asset.contract {
            let input = try abiAddress(recipient) + word(raw)
            let args = try arguments(contract, sender, "transfer(address,uint256)", input)
            let simulation = try await call("wallet/triggerconstantcontract", args)
            guard (simulation["result"] as? JSON)?["result"] as? Bool == true else {
                throw LocalTronError.executionReverted
            }
            if let output = (simulation["constant_result"] as? [String])?.first,
               !output.isEmpty, UInt64(output, radix: 16) != 1 { throw LocalTronError.executionReverted }
            if let rawHex = (simulation["transaction"] as? JSON)?["raw_data_hex"] as? String,
               rawHex.count.isMultiple(of: 2), (100...2000).contains(rawHex.count) {
                bandwidth = UInt64(rawHex.count / 2 + 134)
            }
            if let used = try? integer(simulation["energy_used"]), used > 0 {
                energy = used
            } else {
                let estimate = try await call("wallet/estimateenergy", args)
                guard (estimate["result"] as? JSON)?["result"] as? Bool == true,
                      let used = try? integer(estimate["energy_required"]), used > 0 else {
                    throw LocalTronError.estimateUnavailable
                }
                energy = used
            }
            guard energy <= 20_000_000 else { throw LocalTronError.estimateUnavailable }
            energyPrice = try price("getEnergyFee")
            energyCap = energy * energyPrice * 5 / 4 + 1
            availableEnergy = try remaining("EnergyLimit", "EnergyUsed")
        } else {
            let targetAccount = try await call("wallet/getaccount", to)
            if targetAccount["address"] == nil {
                activation = try price("getCreateNewAccountFeeInSystemContract")
                activationBandwidth = try price("getCreateAccountFee")
            }
        }
        let free = try remaining("freeNetLimit", "freeNetUsed")
        let staked = try remaining("NetLimit", "NetUsed")
        let usableBandwidth = max(free, staked)
        let bandwidthBound = activation > 0 ? activationBandwidth : bandwidth * bytePrice
        expected = activation > 0
            ? activation + (staked < bandwidth ? activationBandwidth : 0)
            : Self.expectedBurn(energy: energy, availableEnergy: availableEnergy, energyPrice: energyPrice,
                                bandwidth: bandwidth, availableBandwidth: usableBandwidth, bytePrice: bytePrice)
        let reserve = activation + bandwidthBound + energyCap
        guard balances.token >= raw else { throw TransferError.funds }
        guard reserve <= maxFee else { throw LocalTronError.provider }
        let need = reserve + (asset.contract == nil ? raw : 0)
        guard balances.native >= need else { throw TransferError.feeFunds(missingSun: String(need - balances.native)) }
        return DeviceTronQuote(sender: sender, recipient: recipient, asset: asset, raw: raw,
                               energy: energy, energyCap: energyCap, reserve: reserve, estimatedBurn: expected, expires: Date().addingTimeInterval(90))
    }

    func sign(_ approved: DeviceTronQuote) async throws -> (id: String, payload: Data) {
        if let endpoint = preferredChainstack() { try await verifyMainnet(endpoint) }
        let fresh = try await quote(sender: approved.sender, recipient: approved.recipient,
                                    asset: approved.asset, raw: approved.raw)
        guard fresh.reserve <= approved.reserve, fresh.energyCap <= approved.energyCap,
              approved.expires > Date() else { throw TransferError.quoteChanged }
        let block = try await call("wallet/getnowblock")
        guard let raw = (block["block_header"] as? JSON)?["raw_data"] as? JSON,
              let root = raw["txTrieRoot"] as? String, let parent = raw["parentHash"] as? String,
              let witness = raw["witness_address"] as? String, let rootData = Data(tronHex: root), rootData.count == 32,
              let parentData = Data(tronHex: parent), parentData.count == 32,
              let witnessData = Data(tronHex: witness), witnessData.count == 21 else { throw LocalTronError.chainHead }
        let time = Int64(Date().timeIntervalSince1970 * 1000)
        let timestamp = try integer(raw["timestamp"])
        let number = try integer(raw["number"])
        let version = try integer(raw["version"] ?? 0)
        guard timestamp <= UInt64(Int64.max), number <= UInt64(Int64.max), version <= UInt64(Int32.max),
              abs(time - Int64(timestamp)) < 90_000 else { throw LocalTronError.chainHead }

        var header = TronBlockHeader()
        header.timestamp = Int64(timestamp)
        header.number = Int64(number)
        header.version = Int32(version)
        header.txTrieRoot = rootData
        header.parentHash = parentData
        header.witnessAddress = witnessData

        var transaction = TronTransaction()
        transaction.timestamp = time
        transaction.expiration = time + 90_000
        transaction.blockHeader = header
        if let contract = approved.asset.contract {
            var transfer = TronTransferTRC20Contract()
            transfer.ownerAddress = approved.sender
            transfer.toAddress = approved.recipient
            transfer.contractAddress = contract
            guard let bytes = Data(tronHex: word(approved.raw)) else { throw LocalTronError.signing }
            transfer.amount = bytes
            transaction.transferTrc20Contract = transfer
            transaction.feeLimit = Int64(approved.energyCap)
        } else {
            var transfer = TronTransferContract()
            transfer.ownerAddress = approved.sender
            transfer.toAddress = approved.recipient
            transfer.amount = Int64(approved.raw)
            transaction.transfer = transfer
        }
        let bytes = try DeviceTronKey.unlock(address: approved.sender)
        guard Date() < approved.expires else { throw TransferError.quoteChanged }
        guard let key = PrivateKey(data: bytes),
              CoinType.tron.deriveAddress(privateKey: key) == approved.sender else { throw LocalTronError.wrongWallet }
        var input = TronSigningInput()
        input.privateKey = bytes
        input.transaction = transaction
        let output: TronSigningOutput = AnySigner.sign(input: input, coin: .tron)
        let id = output.id.tronHex
        guard output.error.rawValue == 0, id.count == 64,
              let payload = output.json.data(using: .utf8),
              let parsed = try JSONSerialization.jsonObject(with: payload) as? JSON,
              let raw = parsed["raw_data"] as? JSON, (raw["contract"] as? [JSON])?.count == 1,
              (parsed["txID"] as? String)?.lowercased() == id else { throw LocalTronError.signing }
        return (id, payload)
    }

    func broadcast(id: String, payload: Data) async throws -> Bool {
        let endpoint = preferredChainstack()
        if let endpoint { try await verifyMainnet(endpoint) }
        let acknowledgement = try await post("wallet/broadcasttransaction", payload, at: endpoint)
        guard acknowledgement["result"] as? Bool == true else {
            let code = acknowledgement["code"] as? String
            if ["SIGERROR", "CONTRACT_VALIDATE_ERROR", "TRANSACTION_EXPIRATION_ERROR"].contains(code) {
                throw LocalTronError.rejected
            }
            throw TransferError.ambiguous
        }
        let returnedID = (acknowledgement["txid"] as? String) ?? (acknowledgement["txID"] as? String)
        guard Self.acceptsBroadcast(true, returnedID: returnedID, originalID: id) else { throw TransferError.ambiguous }
        return true
    }

    func reconcile(_ attempt: DeviceTronAttempt) async throws -> DeviceTronAttempt {
        async let receipt = call("walletsolidity/gettransactioninfobyid", ["value": attempt.id])
        async let transaction = call("walletsolidity/gettransactionbyid", ["value": attempt.id])
        let (info, tx) = try await (receipt, transaction)
        guard (info["id"] as? String)?.lowercased() == attempt.id,
              (tx["txID"] as? String)?.lowercased() == attempt.id,
              info["blockNumber"] != nil else {
            if attempt.state == .checking,
               let accepted = try? await call("wallet/gettransactionbyid", ["value": attempt.id]),
               (accepted["txID"] as? String)?.lowercased() == attempt.id,
               (accepted["raw_data"] as? JSON)?["contract"] != nil {
                var observed = attempt
                observed.state = .pending
                return observed
            }
            return attempt
        }
        var updated = attempt
        updated.fee = try? integer(info["fee"])
        let outcome = (tx["ret"] as? [JSON])?.first?["contractRet"] as? String
        if info["result"] as? String == "FAILED" || (outcome != nil && outcome != "SUCCESS") {
            updated.state = .failed
            return updated
        }
        guard outcome == "SUCCESS" else { return attempt }
        if let contract = attempt.asset.contract {
            let signature = "ddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef"
            let from = try abiAddress(attempt.sender)
            let to = try abiAddress(attempt.recipient)
            let contractHex = String((try Self.addressBytes(contract)).tronHex.dropFirst(2))
            let expected = UInt64(attempt.amount)
            let logs = (info["log"] as? [JSON]) ?? []
            let matching = logs.filter { log in
                let address = (log["address"] as? String)?.lowercased()
                return (address == contractHex || address == "41" + contractHex)
                    && (log["topics"] as? [String])?.map { $0.lowercased() } == [signature, from, to]
                    && (log["data"] as? String).flatMap { UInt64($0, radix: 16) } == expected
            }
            updated.state = matching.count == 1 && (info["receipt"] as? JSON)?["result"] as? String == "SUCCESS"
                ? .confirmed : .verifying
        } else {
            let raw = tx["raw_data"] as? JSON
            let contracts = raw?["contract"] as? [JSON]
            let parameter = contracts?.first?["parameter"] as? JSON
            let value = parameter?["value"] as? JSON
            let from = try Self.addressBytes(attempt.sender).tronHex
            let to = try Self.addressBytes(attempt.recipient).tronHex
            let matches = contracts?.count == 1 && contracts?.first?["type"] as? String == "TransferContract"
                && (value?["owner_address"] as? String)?.lowercased() == from
                && (value?["to_address"] as? String)?.lowercased() == to
                && (try? integer(value?["amount"])) == UInt64(attempt.amount)
            updated.state = matches ? .confirmed : .verifying
        }
        return updated
    }
}
