import CryptoKit
import Foundation
import Testing
@testable import Leihschein

struct LegacyMigrationTests {
    private let folder = FileManager.default.temporaryDirectory
        .appending(path: "leihschein-legacy-\(UUID().uuidString)", directoryHint: .isDirectory)
    private var legacyURL: URL { folder.appending(path: "Leihschein.sqlite") }
    private var encryptedURL: URL { folder.appending(path: "Leihschein.encrypted") }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }

    /// Writes an unencrypted database as app version 1 did. Schema version 1 had no
    /// `signature_baseline` column; schema version 2 added it.
    private func makeLegacyFile(schemaVersion: Int) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let connection = try SQLiteConnection(path: legacyURL.path(percentEncoded: false))
        try connection.execute("""
            CREATE TABLE persons (
                id INTEGER PRIMARY KEY AUTOINCREMENT, last_name TEXT NOT NULL,
                first_name TEXT NOT NULL, street TEXT NOT NULL, postal_code TEXT NOT NULL,
                city TEXT NOT NULL, wbk_number TEXT, hunting_license_number TEXT NOT NULL,
                license_issued_on TEXT NOT NULL, issuing_authority TEXT NOT NULL, signature_png BLOB
            );
            CREATE TABLE weapons (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                owner_id INTEGER NOT NULL REFERENCES persons(id) ON DELETE CASCADE,
                kind TEXT NOT NULL, manufacturer_model TEXT NOT NULL,
                caliber TEXT NOT NULL, serial_number TEXT NOT NULL
            );
            INSERT INTO persons VALUES (7, 'Alt', 'Anna', 'Weg 1', '11111', 'Ort', NULL,
                                        'JS-1', '2020-01-01', 'Amt', X'0102');
            INSERT INTO persons VALUES (9, 'Becker', 'Jana', 'Weg 2', '22222', 'Ort', 'WBK-9',
                                        'JS-2', '2021-06-30', 'Amt', NULL);
            INSERT INTO weapons VALUES (3, 9, 'Flinte', 'Beretta 686', '12/76', 'F-1');
            INSERT INTO weapons VALUES (4, 9, 'Repetierbüchse', 'Sauer 404', '8x57 IS', 'S-2');
            """)
        if schemaVersion >= 2 {
            try connection.execute("ALTER TABLE persons ADD COLUMN signature_baseline REAL;")
            try connection.execute("UPDATE persons SET signature_baseline = 0.8 WHERE id = 7;")
        }
        try connection.setUserVersion(schemaVersion)
    }

    @Test(arguments: [1, 2])
    func dataIsMovedIntoEncryptedDatabaseAndOldFileDeleted(schemaVersion: Int) throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try makeLegacyFile(schemaVersion: schemaVersion)
        let key = SymmetricKey(size: .bits256)

        do {
            let database = try AppDatabase(fileURL: encryptedURL, key: key)
            let summary = try database.migrateLegacyDatabase(at: legacyURL)
            #expect(summary == ImportSummary(addedPersons: 2, existingPersons: 0, addedWeapons: 2, existingWeapons: 0))
        }
        #expect(!exists(legacyURL))

        // Reopened from the encrypted file only.
        let database = try AppDatabase(fileURL: encryptedURL, key: key)
        let persons = try database.fetchPersons()
        #expect(persons.map(\.formalName) == ["Alt, Anna", "Becker, Jana"])
        #expect(persons[0].signaturePNG == Data([1, 2]))
        #expect(persons[0].signatureBaseline == (schemaVersion >= 2 ? 0.8 : nil))
        #expect(persons[1].wbkNumber == "WBK-9")
        #expect(DateCoding.string(from: persons[1].licenseIssuedOn) == "2021-06-30")

        let weapons = try database.fetchWeapons()
        #expect(weapons.map(\.serialNumber).sorted() == ["F-1", "S-2"])
        #expect(weapons.allSatisfy { $0.ownerID == persons[1].id })
    }

    @Test func alreadyImportedDataIsNotDuplicated() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try makeLegacyFile(schemaVersion: 2)
        let database = try AppDatabase()
        var anna = Person.sample(lastName: "Alt", firstName: "Anna")
        anna.huntingLicenseNumber = "JS-1"
        try database.save(anna)

        let summary = try database.migrateLegacyDatabase(at: legacyURL)

        #expect(summary?.addedPersons == 1)
        #expect(summary?.existingPersons == 1)
        #expect(try database.fetchPersons().count == 2)
    }

    @Test func withoutOldFileNothingHappens() throws {
        let database = try AppDatabase()
        #expect(try database.migrateLegacyDatabase(at: legacyURL) == nil)
    }

    @Test func unreadableOldFileIsKept() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("keine Datenbank".utf8).write(to: legacyURL)
        let database = try AppDatabase()

        #expect(throws: (any Error).self) {
            try database.migrateLegacyDatabase(at: legacyURL)
        }
        #expect(exists(legacyURL))
        #expect(try database.fetchPersons().isEmpty)
    }
}
