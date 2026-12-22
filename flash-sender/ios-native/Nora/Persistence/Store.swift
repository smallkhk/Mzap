import Foundation
import Security

struct SavedRecipient: Codable, Identifiable {
    let id: UUID
    let scope: String
    let label: String
    let address: String
}

enum Store {
    static func load<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }
    static func save<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { UserDefaults.standard.set(data, forKey: key) }
    }
    static func clear(_ key: String) { UserDefaults.standard.removeObject(forKey: key) }

    private static func attemptFile(_ namespace: UUID) throws -> URL {
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
        return base.appendingPathComponent("nora-attempt-" + namespace.uuidString)
    }
    static func attempt(_ namespace: UUID) -> String? {
        guard let file = try? attemptFile(namespace), let data = try? Data(contentsOf: file),
              let value = String(data: data, encoding: .utf8), UUID(uuidString: value) != nil else { return nil }
        return value
    }
    static func reserveAttempt(_ value: String, namespace: UUID) throws {
        try Data(value.utf8).write(to: attemptFile(namespace), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
    static func clearAttempt(_ namespace: UUID) {
        if let file = try? attemptFile(namespace) { try? FileManager.default.removeItem(at: file) }
    }

    private static func query(_ namespace: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "tech.nora.flashsender.installation",
         kSecAttrAccount as String: namespace.uuidString]
    }

    static func key(_ namespace: UUID) -> String? {
        var lookup = query(namespace)
        lookup[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(lookup as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    static func saveKey(_ credential: String, namespace: UUID) throws {
        var item = query(namespace)
        item[kSecValueData as String] = Data(credential.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw TransferError.authorization }
    }
    static func replaceKey(_ credential: String, namespace: UUID) throws {
        let updated = SecItemUpdate(query(namespace) as CFDictionary,
                                    [kSecValueData as String: Data(credential.utf8)] as CFDictionary)
        if updated == errSecItemNotFound { try saveKey(credential, namespace: namespace) }
        else if updated != errSecSuccess { throw TransferError.authorization }
    }

    static func removeKey(_ namespace: UUID) {
        SecItemDelete(query(namespace) as CFDictionary)
    }
}
