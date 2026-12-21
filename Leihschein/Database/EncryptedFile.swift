import CryptoKit
import Foundation

/// Reads and writes a file encrypted with AES-256-GCM.
///
/// Layout: the 4-byte magic "LSDB", a 1-byte format version, then the AES-GCM sealed box
/// (12-byte nonce, ciphertext, 16-byte tag). Magic and version are authenticated as well,
/// so any change to the file makes decryption fail instead of yielding garbage.
nonisolated enum EncryptedFile {
    private static let magic = Data("LSDB".utf8)
    private static let version: UInt8 = 1
    private static var header: Data { magic + [version] }

    static func encrypt(_ plaintext: Data, with key: SymmetricKey) throws -> Data {
        let box = try AES.GCM.seal(plaintext, using: key, authenticating: header)
        guard let combined = box.combined else { throw EncryptedFileError.damaged }
        return header + combined
    }

    static func decrypt(_ file: Data, with key: SymmetricKey) throws -> Data {
        guard file.count > header.count, file.prefix(magic.count) == magic else {
            throw EncryptedFileError.damaged
        }
        guard file[file.startIndex + magic.count] == version else {
            throw EncryptedFileError.unsupportedVersion
        }
        do {
            let box = try AES.GCM.SealedBox(combined: file.dropFirst(header.count))
            return try AES.GCM.open(box, using: key, authenticating: header)
        } catch {
            throw EncryptedFileError.wrongKeyOrDamaged
        }
    }

    static func read(from url: URL, with key: SymmetricKey) throws -> Data {
        try decrypt(Data(contentsOf: url), with: key)
    }

    /// Writes atomically, so an interrupted write never leaves a half-written file behind.
    static func write(_ plaintext: Data, to url: URL, with key: SymmetricKey) throws {
        var options: Data.WritingOptions = [.atomic]
        #if os(iOS)
        options.insert(.completeFileProtectionUnlessOpen)
        #endif
        try encrypt(plaintext, with: key).write(to: url, options: options)
    }
}

nonisolated enum EncryptedFileError: LocalizedError, Equatable {
    case damaged
    case unsupportedVersion
    case wrongKeyOrDamaged

    var errorDescription: String? {
        switch self {
        case .damaged:
            "Die Datenbankdatei ist beschädigt."
        case .unsupportedVersion:
            "Die Datenbankdatei stammt von einer neueren Version von Leihschein."
        case .wrongKeyOrDamaged:
            "Die Datenbank konnte nicht entschlüsselt werden. Der Schlüssel passt nicht oder die Datei ist beschädigt."
        }
    }
}
