import CryptoKit
import Foundation
import Security

/// Where the database key is kept. Abstracted so tests do not touch the real keychain.
nonisolated protocol DatabaseKeyStore {
    func loadKey() throws -> SymmetricKey?
    func storeKey(_ key: SymmetricKey) throws
    func deleteKey() throws
}

/// Keeps the 256-bit database key as a generic password in the user's keychain.
///
/// On macOS this is the login keychain, which is encrypted with the user's login password.
/// The app only reads the key after Touch ID (or the Mac password) succeeded, see `AppSession`.
nonisolated struct KeychainKeyStore: DatabaseKeyStore {
    private let service = (Bundle.main.bundleIdentifier ?? "de.leihschein.Leihschein") + ".database-key"
    private let account = "database"

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    func loadKey() throws -> SymmetricKey? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data, data.count == 32 else { throw KeychainError.invalidKey }
            return SymmetricKey(data: data)
        case errSecItemNotFound:
            return nil
        default:
            throw KeychainError.status(status)
        }
    }

    func storeKey(_ key: SymmetricKey) throws {
        var item = baseQuery
        item[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
        item[kSecAttrLabel as String] = "Leihschein – Datenbankschlüssel"
        #if os(iOS)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        #endif
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError.status(status) }
    }

    func deleteKey() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.status(status)
        }
    }
}

nonisolated enum KeychainError: LocalizedError, Equatable {
    case invalidKey
    case status(OSStatus)

    var errorDescription: String? {
        switch self {
        case .invalidKey:
            return "Der Datenbankschlüssel im Schlüsselbund ist ungültig."
        case .status(let status):
            let detail = SecCopyErrorMessageString(status, nil) as String? ?? "Fehler \(status)"
            return "Zugriff auf den Schlüsselbund fehlgeschlagen: \(detail)"
        }
    }
}
