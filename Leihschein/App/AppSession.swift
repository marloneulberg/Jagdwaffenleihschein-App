import Foundation
import LocalAuthentication
import Observation
import os

/// Unlocks the encrypted database at launch.
///
/// The user authenticates with Touch ID (or Face ID on iOS), falling back to the device
/// password. Only afterwards is the key read from the keychain and the database decrypted.
@Observable
final class AppSession {
    enum Phase {
        case locked
        case unlocking
        case unlocked(PersonStore)
        /// The database could not be opened. `canReset` is true when the data is unrecoverable
        /// (key missing or file not decryptable), so starting over is the only way forward.
        case failed(message: String, canReset: Bool)
    }

    private(set) var phase: Phase = .locked
    /// Message of the last failed or cancelled authentication, shown on the lock screen.
    private(set) var authenticationMessage: String?

    private let keyStore: DatabaseKeyStore

    init(keyStore: DatabaseKeyStore = KeychainKeyStore()) {
        self.keyStore = keyStore
    }

    /// Name of the biometric method of this device, for button titles.
    var biometryName: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .faceID: return "Face ID"
        case .opticID: return "Optic ID"
        case .touchID: return "Touch ID"
        default: return "Passwort"
        }
    }

    func unlock() async {
        guard case .locked = phase else { return }
        phase = .unlocking
        authenticationMessage = nil

        let context = LAContext()
        context.localizedCancelTitle = "Abbrechen"
        var policyError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &policyError) else {
            phase = .locked
            authenticationMessage = policyError?.localizedDescription
                ?? "Auf diesem Gerät ist keine Anmeldung mit Touch ID oder Passwort eingerichtet."
            return
        }

        do {
            // macOS shows this as "„Leihschein“ möchte die Datenbank entsperren."
            try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "die Datenbank entsperren")
        } catch let error as LAError where [.userCancel, .systemCancel, .appCancel].contains(error.code) {
            phase = .locked
            return
        } catch {
            phase = .locked
            authenticationMessage = error.localizedDescription
            return
        }

        openDatabase()
    }

    /// Deletes the database and its key, then starts with an empty database.
    func resetDatabase() {
        do {
            try AppDatabase.reset(at: AppDatabase.defaultURL(), keyStore: keyStore)
            openDatabase()
        } catch {
            phase = .failed(message: error.localizedDescription, canReset: true)
        }
    }

    /// Silently moves the data of version 1's unencrypted file into the encrypted database.
    /// A failure is only logged: the old file stays and the next launch tries again.
    private func migrateLegacyDatabase(into database: AppDatabase) {
        do {
            if let summary = try database.migrateLegacyDatabase(at: AppDatabase.legacyURL()) {
                Self.logger.info("Migrated version 1 database: \(summary.addedPersons) persons, \(summary.addedWeapons) weapons added")
            }
        } catch {
            Self.logger.error("Migrating the version 1 database failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private static let logger = Logger(subsystem: "de.leihschein.Leihschein", category: "Migration")

    private func openDatabase() {
        do {
            let database = try AppDatabase.openEncrypted(at: AppDatabase.defaultURL(), keyStore: keyStore)
            migrateLegacyDatabase(into: database)
            phase = .unlocked(PersonStore(database: database))
        } catch {
            let canReset = error is DatabaseOpenError || error is EncryptedFileError
            phase = .failed(message: error.localizedDescription, canReset: canReset)
        }
    }
}
