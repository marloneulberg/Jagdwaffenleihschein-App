import CryptoKit
import Foundation
import Testing
@testable import Leihschein

/// Keeps the key in memory instead of the keychain.
private final class MemoryKeyStore: DatabaseKeyStore {
    var key: SymmetricKey?

    func loadKey() throws -> SymmetricKey? { key }
    func storeKey(_ key: SymmetricKey) throws { self.key = key }
    func deleteKey() throws { key = nil }
}

struct EncryptedDatabaseTests {
    private let url = FileManager.default.temporaryDirectory
        .appending(path: "leihschein-test-\(UUID().uuidString).encrypted")

    private func removeFile() {
        try? FileManager.default.removeItem(at: url)
    }

    @Test func reopeningKeepsData() throws {
        defer { removeFile() }
        let key = SymmetricKey(size: .bits256)

        do {
            let database = try AppDatabase(fileURL: url, key: key)
            let owner = try database.save(Person.sample())
            try database.save(Weapon.sample(ownerID: owner.id))
        }
        let reopened = try AppDatabase(fileURL: url, key: key)
        #expect(try reopened.fetchPersons().map(\.lastName) == ["Mustermann"])
        #expect(try reopened.fetchWeapons().count == 1)
    }

    @Test func fileContainsNoPlaintext() throws {
        defer { removeFile() }
        let database = try AppDatabase(fileURL: url, key: SymmetricKey(size: .bits256))
        try database.save(Person.sample(lastName: "Geheimname"))

        let file = try Data(contentsOf: url)
        #expect(file.prefix(4) == Data("LSDB".utf8))
        #expect(file.range(of: Data("Geheimname".utf8)) == nil)
        #expect(file.range(of: Data("SQLite format 3".utf8)) == nil)
    }

    @Test func wrongKeyIsRejected() throws {
        defer { removeFile() }
        _ = try AppDatabase(fileURL: url, key: SymmetricKey(size: .bits256))

        #expect(throws: EncryptedFileError.wrongKeyOrDamaged) {
            try AppDatabase(fileURL: url, key: SymmetricKey(size: .bits256))
        }
    }

    @Test func tamperedFileIsRejected() throws {
        let key = SymmetricKey(size: .bits256)
        var file = try EncryptedFile.encrypt(Data("Hallo".utf8), with: key)
        file[file.count - 1] ^= 0xFF

        #expect(throws: EncryptedFileError.wrongKeyOrDamaged) {
            try EncryptedFile.decrypt(file, with: key)
        }
        #expect(throws: EncryptedFileError.damaged) {
            try EncryptedFile.decrypt(Data("kaputt".utf8), with: key)
        }
    }

    @Test func importIsSavedAndUnreadableFileChangesNothing() throws {
        defer { removeFile() }
        let key = SymmetricKey(size: .bits256)
        let database = try AppDatabase(fileURL: url, key: key)
        try database.save(Person.sample())
        let before = try EncryptedFile.read(from: url, with: key)

        var export = DataExport(persons: [Person.sample(lastName: "Neu")], weapons: [])
        export.persons.append(export.persons[0])
        export.persons[1].lastName = "Zweit"
        export.persons[1].weapons = [.init(kind: "Flinte", manufacturerModel: "X", caliber: "12/70", serialNumber: "1")]
        try database.importData(export)
        #expect(try database.fetchPersons().count == 3)

        // A file that the import cannot read changes nothing.
        let afterSuccess = try EncryptedFile.read(from: url, with: key)
        #expect(afterSuccess != before)
        #expect(throws: DataExchangeError.self) {
            try database.importData(DataExport.decode(from: Data("{}".utf8)))
        }
        #expect(try EncryptedFile.read(from: url, with: key) == afterSuccess)
    }

    @Test func firstLaunchCreatesKeyAndLaterLaunchesReuseIt() throws {
        defer { removeFile() }
        let keyStore = MemoryKeyStore()

        let first = try AppDatabase.openEncrypted(at: url, keyStore: keyStore)
        try first.save(Person.sample())
        #expect(keyStore.key != nil)

        let second = try AppDatabase.openEncrypted(at: url, keyStore: keyStore)
        #expect(try second.fetchPersons().count == 1)
    }

    @Test func missingKeyIsReportedAndResetStartsOver() throws {
        defer { removeFile() }
        let keyStore = MemoryKeyStore()
        try AppDatabase.openEncrypted(at: url, keyStore: keyStore).save(Person.sample())
        keyStore.key = nil

        #expect(throws: DatabaseOpenError.keyMissing) {
            try AppDatabase.openEncrypted(at: url, keyStore: keyStore)
        }

        try AppDatabase.reset(at: url, keyStore: keyStore)
        let fresh = try AppDatabase.openEncrypted(at: url, keyStore: keyStore)
        #expect(try fresh.fetchPersons().isEmpty)
    }
}
