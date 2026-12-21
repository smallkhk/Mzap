import Foundation
import WalletCore

actor TronNode {
    private typealias JSON = [String: Any]
    private let session = URLSession(configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)
    private let origin = URL(string: "https://api.trongrid.io")!
    private let maxFee: UInt64 = 100_000_000

    private func call(_ path: String, _ values: JSON = [:]) async throws -> JSON {
        let payload = try JSONSerialization.data(withJSONObject: values)
        return try await post(path, payload)
    }

    private func post(_ path: String, _ payload: Data) async throws -> JSON {
        var request = URLRequest(url: origin.appendingPathComponent(path), timeoutInterval: 12)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = payload
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse,
              (200..<300).contains(response.statusCode),
              let object = try JSONSerialization.jsonObject(with: data) as? JSON,
              object["Error"] == nil, object["error"] == nil else { throw LocalTronError.provider }
        return object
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

    func token(_ contract: String, owner: String) async throws -> DeviceTronAsset {
        let normalized = try Self.addressBytes(contract)
        guard Base58.encode(data: normalized) == contract else { throw LocalTronError.invalidToken }
        let decimals = try await constant(contract, owner, "decimals()")
        guard decimals <= 36 else { throw LocalTronError.invalidToken }
        _ = try await constant(contract, owner, "balanceOf(address)", abiAddress(owner))
        return DeviceTronAsset(contract: contract, decimals: Int(decimals))
    }

    func balances(_ asset: DeviceTronAsset, owner: String) async throws -> (token: UInt64, native: UInt64) {
        async let wallet = call("wallet/getaccount", target(owner))
        if let contract = asset.contract {
            async let balance = constant(contract, owner, "balanceOf(address)", abiAddress(owner))
            return (try await balance, try integer((try await wallet)["balance"] ?? 0))
        }
        let balance = try integer((try await wallet)["balance"] ?? 0)
        return (balance, balance)
    }

    func quote(sender: String, recipient: String, asset: DeviceTronAsset, raw: UInt64) async throws -> DeviceTronQuote {
        guard raw > 0, raw <= UInt64(Int64.max), sender != recipient else { throw TransferError.recipient }
        let to = try target(recipient)
        async let fees = call("wallet/getchainparameters")
        async let funds = balances(asset, owner: sender)
        async let destination = call("wallet/getaccount", to)
        let parameters = try await fees
        func price(_ key: String) throws -> UInt64 {
            let values = parameters["chainParameter"] as? [JSON]
            let value = try integer(values?.first(where: { $0["key"] as? String == key })?["value"])
            guard value > 0, value <= maxFee else { throw LocalTronError.provider }
            return value
        }

        var energy: UInt64 = 0
        var energyCap: UInt64 = 0
        var reserve = try 512 * price("getTransactionFee")
        if let contract = asset.contract {
            let input = try abiAddress(recipient) + word(raw)
            async let preview = simulate(contract, sender, "transfer(address,uint256)", input)
            async let decimals = constant(contract, sender, "decimals()")
            let simulated = try await preview
            guard let used = simulated.energy, used > 0, used <= 20_000_000,
                  simulated.value == 1, try await decimals == UInt64(asset.decimals) else {
                throw LocalTronError.provider
            }
            energy = used
            energyCap = try energy * price("getEnergyFee") * 5 / 4 + 1
            reserve += energyCap
        } else if (try await destination)["address"] == nil {
            reserve += try price("getCreateNewAccountFeeInSystemContract") + price("getCreateAccountFee")
        }

        let balances = try await funds
        guard balances.token >= raw else { throw TransferError.funds }
        guard reserve <= maxFee else { throw LocalTronError.provider }
        let need = reserve + (asset.contract == nil ? raw : 0)
        guard balances.native >= need else { throw TransferError.feeFunds(missingSun: String(need - balances.native)) }
        return DeviceTronQuote(sender: sender, recipient: recipient, asset: asset, raw: raw,
                               energy: energy, energyCap: energyCap, reserve: reserve, expires: Date().addingTimeInterval(45))
    }

    func sign(_ approved: DeviceTronQuote) async throws -> (id: String, payload: Data) {
        let fresh = try await quote(sender: approved.sender, recipient: approved.recipient,
                                    asset: approved.asset, raw: approved.raw)
        guard fresh.reserve <= approved.reserve, fresh.energyCap <= approved.energyCap,
              approved.expires > Date() else { throw TransferError.quoteChanged }
        let block = try await call("wallet/getnowblock")
        guard let raw = (block["block_header"] as? JSON)?["raw_data"] as? JSON,
              let root = raw["txTrieRoot"] as? String, let parent = raw["parentHash"] as? String,
              let witness = raw["witness_address"] as? String, let rootData = Data(tronHex: root), rootData.count == 32,
              let parentData = Data(tronHex: parent), parentData.count == 32,
              let witnessData = Data(tronHex: witness), witnessData.count == 21 else { throw LocalTronError.provider }
        let time = Int64(Date().timeIntervalSince1970 * 1000)
        let timestamp = try integer(raw["timestamp"])
        let number = try integer(raw["number"])
        let version = try integer(raw["version"] ?? 0)
        guard timestamp <= UInt64(Int64.max), number <= UInt64(Int64.max), version <= UInt64(Int32.max),
              abs(time - Int64(timestamp)) < 90_000 else { throw LocalTronError.provider }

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
        guard Date() < approved.expires, let key = PrivateKey(data: bytes),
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
        let acknowledgement = try await post("wallet/broadcasttransaction", payload)
        return acknowledgement["result"] as? Bool == true && (acknowledgement["txid"] as? String)?.lowercased() == id
    }

    func reconcile(_ attempt: DeviceTronAttempt) async throws -> DeviceTronAttempt {
        async let receipt = call("walletsolidity/gettransactioninfobyid", ["value": attempt.id])
        async let transaction = call("walletsolidity/gettransactionbyid", ["value": attempt.id])
        let (info, tx) = try await (receipt, transaction)
        guard (info["id"] as? String)?.lowercased() == attempt.id,
              (tx["txID"] as? String)?.lowercased() == attempt.id,
              info["blockNumber"] != nil else { return attempt }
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
            updated.state = .confirmed
        }
        return updated
    }
}
