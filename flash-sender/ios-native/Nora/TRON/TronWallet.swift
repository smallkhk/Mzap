import Foundation
import LocalAuthentication
import Security
import WalletCore

enum LocalTronError: LocalizedError {
    case readFailed(String), chainHead, rateLimit, rejected, activation, estimateUnavailable, executionReverted, credential, invalidSecret, invalidToken, wrongWallet, provider, outstanding, keychain, signing, approval
    var errorDescription: String? {
        switch self {
        case .readFailed(let step): "Could not read \(step) from the TRON provider. Check your API key or read fallback in Settings → TRON Wallet."
        case .chainHead: "The provider returned an invalid or stale TRON block. Review the transfer again."
        case .rateLimit: "TronGrid is rate limiting requests. Add a TronGrid API key in Settings or try again shortly."
        case .rejected: "The network rejected this transfer before accepting it. Review a fresh quote to try again."
        case .activation: "The sending address needs an activated TRON account with TRX for fees."
        case .estimateUnavailable: "The provider could not estimate Energy for this token. No transaction was sent."
        case .executionReverted: "Token simulation reverted or declined the transfer. Check the recipient and token restrictions."
        case .credential: "TronGrid rejected the API key. Check Settings → TRON Wallet."
        case .invalidSecret: "Enter a valid TRON private key or 12-word recovery phrase."
        case .invalidToken: "This address did not return supported TRC‑20 token metadata."
        case .wrongWallet: "The reviewed transfer does not match the current device wallet."
        case .provider: "The TRON node returned incomplete data. Check the active connection in Settings → TRON Wallet."
        case .outstanding: "Check the pending transfer before sending again."
        case .keychain: "The iPhone could not access the protected wallet."
        case .signing: "The device could not sign the reviewed transfer."
        case .approval: "Confirm with Face ID or your device passcode to send."
        }
    }
}

extension Data {
    init?(tronHex text: String) {
        guard text.utf8.count.isMultiple(of: 2), text.utf8.count <= 4096,
              text.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) })
        else { return nil }
        var bytes: [UInt8] = []
        var index = text.startIndex
        while index < text.endIndex {
            let end = text.index(index, offsetBy: 2, limitedBy: text.endIndex) ?? text.endIndex
            guard let byte = UInt8(text[index..<end], radix: 16) else { return nil }
            bytes.append(byte)
            index = end
        }
        self.init(bytes)
    }
    var tronHex: String { map { String(format: "%02x", $0) }.joined() }
}

enum DeviceTronKey {
    private static let service = "tech.nora.flashsender.tron.mainnet"
    private static func item(address: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: address,
         kSecUseDataProtectionKeychain as String: true]
    }

    static func install(_ text: String) throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = trimmed.decomposedStringWithCompatibilityMapping
            .split(whereSeparator: \.isWhitespace)
        let key: PrivateKey
        if words.count == 12, let wallet = HDWallet(mnemonic: words.joined(separator: " "), passphrase: "") {
            key = wallet.getKeyForCoin(coin: .tron)
        } else {
            let hex = trimmed.hasPrefix("0x") ? String(trimmed.dropFirst(2)) : trimmed
            guard hex.count == 64, let bytes = Data(tronHex: hex),
                  PrivateKey.isValid(data: bytes, curve: .secp256k1), let imported = PrivateKey(data: bytes) else {
                throw LocalTronError.invalidSecret
            }
            key = imported
        }
        let address = CoinType.tron.deriveAddress(privateKey: key)
        guard let access = SecAccessControlCreateWithFlags(nil,
            kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .userPresence, nil) else {
            throw LocalTronError.keychain
        }
        var query = item(address: address)
        query[kSecAttrAccessControl as String] = access
        query[kSecValueData as String] = key.data
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess || status == errSecDuplicateItem else { throw LocalTronError.keychain }
        return address
    }

    static func unlock(address: String) throws -> Data {
        var query = item(address: address)
        query[kSecReturnData as String] = true
        let context = LAContext()
        context.localizedReason = "Authorize the reviewed TRON Mainnet transfer"
        query[kSecUseAuthenticationContext as String] = context
        var value: CFTypeRef?
        let code = SecItemCopyMatching(query as CFDictionary, &value)
        guard code == errSecSuccess, let bytes = value as? Data, bytes.count == 32 else {
            if code == errSecUserCanceled || code == errSecAuthFailed { throw LocalTronError.approval }
            throw LocalTronError.keychain
        }
        return bytes
    }

    static func remove(address: String) throws {
        let status = SecItemDelete(item(address: address) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw LocalTronError.keychain }
    }
}

struct DeviceTronAsset: Codable, Identifiable, Equatable {
    let contract: String?
    let decimals: Int
    var name: String? = nil
    var symbol: String? = nil
    var id: String { contract ?? "trx" }
    var label: String { contract == nil ? "TRX" : symbol ?? ("TRC‑20 · " + String(id.prefix(6)) + "…" + String(id.suffix(4))) }
    static let trx = DeviceTronAsset(contract: nil, decimals: 6)
}

struct DeviceTronQuote: Identifiable {
    let id = UUID()
    let sender: String
    let recipient: String
    let asset: DeviceTronAsset
    let raw: UInt64
    let energy: UInt64
    let energyCap: UInt64
    let reserve: UInt64
    var estimatedBurn: UInt64? = nil
    let expires: Date
    var display: String {
        let value = ExactAmount.display(String(raw), decimals: asset.decimals) ?? String(raw)
        guard asset.decimals >= 2 else { return value }
        let pieces = value.split(separator: ".")
        if pieces.count == 1 { return value + ".00" }
        return pieces[1].count == 1 ? value + "0" : value
    }
}

struct DeviceTronAttempt: Codable, Identifiable {
    let id: String
    let sender: String
    let recipient: String
    let asset: DeviceTronAsset
    let amount: String
    let createdAt: Date
    var state: State
    var fee: UInt64?
    enum State: String, Codable {
        case checking = "Checking submission"
        case pending = "Awaiting confirmation"
        case confirmed = "Confirmed"
        case failed = "Execution failed"
        case verifying = "Verifying transfer details"
        var outstanding: Bool { self != .confirmed && self != .failed }
        var blocksNewSend: Bool { self == .checking }
    }
}
