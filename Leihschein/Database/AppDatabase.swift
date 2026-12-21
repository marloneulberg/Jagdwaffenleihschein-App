import CryptoKit
import Foundation

/// Persistence for persons and their weapons.
///
/// The database runs in memory. After every committed change, the whole database is
/// serialized, encrypted with AES-256-GCM and written atomically to one file, so no
/// unencrypted data ever touches the disk.
nonisolated final class AppDatabase {
    private let connection: SQLiteConnection
    /// File and key the database is saved to; nil for a throwaway in-memory database.
    private let storage: (url: URL, key: SymmetricKey)?
    /// True while a write is running, so nested writes join it and save only once.
    private var isWriting = false

    /// A throwaway in-memory database that is never saved (tests, previews).
    convenience init() throws {
        try self.init(storage: nil)
    }

    /// Opens the encrypted database at `fileURL`, or creates it if the file does not exist.
    convenience init(fileURL: URL, key: SymmetricKey) throws {
        try self.init(storage: (fileURL, key))
    }

    private init(storage: (url: URL, key: SymmetricKey)?) throws {
        connection = try SQLiteConnection(path: ":memory:")
        self.storage = storage
        if let storage, FileManager.default.fileExists(atPath: storage.url.path(percentEncoded: false)) {
            try connection.deserialize(EncryptedFile.read(from: storage.url, with: storage.key))
        }
        try migrate()
    }

    /// Opens the encrypted database at `url` with the key from `keyStore`.
    ///
    /// On first launch (no file, no key) a new random key is created and stored.
    /// A file without a key can never be decrypted again and is reported as `keyMissing`.
    static func openEncrypted(at url: URL, keyStore: DatabaseKeyStore) throws -> AppDatabase {
        if let key = try keyStore.loadKey() {
            return try AppDatabase(fileURL: url, key: key)
        }
        guard !FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
            throw DatabaseOpenError.keyMissing
        }
        let key = SymmetricKey(size: .bits256)
        try keyStore.storeKey(key)
        return try AppDatabase(fileURL: url, key: key)
    }

    /// Deletes the database file and its key. All data is lost.
    static func reset(at url: URL, keyStore: DatabaseKeyStore) throws {
        if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            try FileManager.default.removeItem(at: url)
        }
        try keyStore.deleteKey()
    }

    // MARK: - Locations

    /// Location of the app's encrypted database file.
    ///
    /// The file lives in `~/Library/Application Support/<bundle id>/` (on iOS inside the
    /// app container). On macOS it therefore survives moving the app to the Trash, while
    /// uninstallers such as AppCleaner find and remove it via the bundle identifier.
    static func defaultURL() throws -> URL {
        try supportFolder().appending(path: "Leihschein.encrypted")
    }

    /// The unencrypted SQLite file of app version 1.x.
    static func legacyURL() throws -> URL {
        try supportFolder().appending(path: "Leihschein.sqlite")
    }

    private static func supportFolder() throws -> URL {
        let fileManager = FileManager.default
        let support = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let folderName = Bundle.main.bundleIdentifier ?? "de.leihschein.Leihschein"
        let folder = support.appending(path: folderName, directoryHint: .isDirectory)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    // MARK: - Writing

    /// Runs `body` in a transaction and then saves the encrypted file.
    /// Nested calls join the outer write, so the file is written once at the end.
    private func write<T>(_ body: () throws -> T) throws -> T {
        if isWriting { return try body() }
        isWriting = true
        defer { isWriting = false }
        let value = try connection.transaction(body)
        try persist()
        return value
    }

    private func persist() throws {
        guard let storage else { return }
        try EncryptedFile.write(connection.serialize(), to: storage.url, with: storage.key)
    }

    // MARK: - Schema

    /// Applies all migrations newer than the stored schema version.
    private func migrate() throws {
        let migrations: [String] = [
            // Version 1: initial schema of the encrypted database (app version 2.0.0).
            """
            CREATE TABLE persons (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                last_name TEXT NOT NULL,
                first_name TEXT NOT NULL,
                street TEXT NOT NULL,
                postal_code TEXT NOT NULL,
                city TEXT NOT NULL,
                wbk_number TEXT,
                hunting_license_number TEXT NOT NULL,
                license_issued_on TEXT NOT NULL,
                issuing_authority TEXT NOT NULL,
                signature_png BLOB,
                signature_baseline REAL
            );
            CREATE TABLE weapons (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                owner_id INTEGER NOT NULL REFERENCES persons(id) ON DELETE CASCADE,
                kind TEXT NOT NULL,
                manufacturer_model TEXT NOT NULL,
                caliber TEXT NOT NULL,
                serial_number TEXT NOT NULL
            );
            CREATE INDEX weapons_owner_id ON weapons(owner_id);
            """,
        ]

        let currentVersion = connection.userVersion
        guard currentVersion < migrations.count else { return }

        try write {
            for version in currentVersion..<migrations.count {
                try connection.execute(migrations[version])
            }
            try connection.setUserVersion(migrations.count)
        }
    }

    // MARK: - Persons

    func fetchPersons() throws -> [Person] {
        try connection.query("SELECT * FROM persons")
            .map(Self.person(from:))
            .sorted { lhs, rhs in
                let byLastName = lhs.lastName.localizedStandardCompare(rhs.lastName)
                if byLastName != .orderedSame { return byLastName == .orderedAscending }
                return lhs.firstName.localizedStandardCompare(rhs.firstName) == .orderedAscending
            }
    }

    /// Inserts or updates the person and returns it with its row id set.
    @discardableResult
    func save(_ person: Person) throws -> Person {
        let person = person.trimmed()
        let values: [SQLValue] = [
            .text(person.lastName),
            .text(person.firstName),
            .text(person.street),
            .text(person.postalCode),
            .text(person.city),
            person.wbkNumber.isEmpty ? .null : .text(person.wbkNumber),
            .text(person.huntingLicenseNumber),
            .text(DateCoding.string(from: person.licenseIssuedOn)),
            .text(person.issuingAuthority),
            person.signaturePNG.map(SQLValue.blob) ?? .null,
            person.signaturePNG == nil ? .null : person.signatureBaseline.map(SQLValue.real) ?? .null,
        ]

        return try write {
            if person.isPersisted {
                try connection.run(
                    """
                    UPDATE persons SET
                        last_name = ?, first_name = ?, street = ?, postal_code = ?, city = ?,
                        wbk_number = ?, hunting_license_number = ?, license_issued_on = ?,
                        issuing_authority = ?, signature_png = ?, signature_baseline = ?
                    WHERE id = ?
                    """,
                    values + [.integer(person.id)]
                )
                return person
            } else {
                try connection.run(
                    """
                    INSERT INTO persons (
                        last_name, first_name, street, postal_code, city, wbk_number,
                        hunting_license_number, license_issued_on, issuing_authority, signature_png,
                        signature_baseline
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    values
                )
                var saved = person
                saved.id = connection.lastInsertRowID
                return saved
            }
        }
    }

    /// Deletes the person together with all of their weapons.
    func deletePerson(id: Int64) throws {
        try write { try connection.run("DELETE FROM persons WHERE id = ?", [.integer(id)]) }
    }

    // MARK: - Weapons

    func fetchWeapons() throws -> [Weapon] {
        try connection.query("SELECT * FROM weapons ORDER BY kind COLLATE NOCASE, manufacturer_model COLLATE NOCASE, id")
            .map(Self.weapon(from:))
    }

    /// Inserts or updates the weapon and returns it with its row id set.
    @discardableResult
    func save(_ weapon: Weapon) throws -> Weapon {
        let weapon = weapon.trimmed()
        let values: [SQLValue] = [
            .integer(weapon.ownerID),
            .text(weapon.kind),
            .text(weapon.manufacturerModel),
            .text(weapon.caliber),
            .text(weapon.serialNumber),
        ]

        return try write {
            if weapon.isPersisted {
                try connection.run(
                    """
                    UPDATE weapons SET owner_id = ?, kind = ?, manufacturer_model = ?, caliber = ?, serial_number = ?
                    WHERE id = ?
                    """,
                    values + [.integer(weapon.id)]
                )
                return weapon
            } else {
                try connection.run(
                    """
                    INSERT INTO weapons (owner_id, kind, manufacturer_model, caliber, serial_number)
                    VALUES (?, ?, ?, ?, ?)
                    """,
                    values
                )
                var saved = weapon
                saved.id = connection.lastInsertRowID
                return saved
            }
        }
    }

    func deleteWeapon(id: Int64) throws {
        try write { try connection.run("DELETE FROM weapons WHERE id = ?", [.integer(id)]) }
    }

    // MARK: - Import

    /// Merges an export into the database in a single transaction.
    ///
    /// A person counts as already present when first name, last name and hunting license
    /// number match; their existing data is kept, but weapons missing for them are added.
    /// A weapon counts as present when its owner already has one with the same serial number
    /// and manufacturer/model. Importing the same file twice therefore changes nothing.
    @discardableResult
    func importData(_ export: DataExport) throws -> ImportSummary {
        try write {
            var summary = ImportSummary()
            var persons = try fetchPersons()
            let weapons = try fetchWeapons()

            for record in export.persons {
                let incoming = record.person().trimmed()
                let owner: Person
                var ownedWeapons: [Weapon]
                if let existing = persons.first(where: { Self.isSamePerson($0, incoming) }) {
                    owner = existing
                    ownedWeapons = weapons.filter { $0.ownerID == existing.id }
                    summary.existingPersons += 1
                } else {
                    owner = try save(incoming)
                    persons.append(owner)
                    ownedWeapons = []
                    summary.addedPersons += 1
                }

                for weaponRecord in record.weapons {
                    let weapon = weaponRecord.weapon(ownerID: owner.id).trimmed()
                    if ownedWeapons.contains(where: { Self.isSameWeapon($0, weapon) }) {
                        summary.existingWeapons += 1
                    } else {
                        ownedWeapons.append(try save(weapon))
                        summary.addedWeapons += 1
                    }
                }
            }
            return summary
        }
    }

    private static func isSamePerson(_ lhs: Person, _ rhs: Person) -> Bool {
        matches(lhs.lastName, rhs.lastName)
            && matches(lhs.firstName, rhs.firstName)
            && matches(lhs.huntingLicenseNumber, rhs.huntingLicenseNumber)
    }

    private static func isSameWeapon(_ lhs: Weapon, _ rhs: Weapon) -> Bool {
        matches(lhs.serialNumber, rhs.serialNumber) && matches(lhs.manufacturerModel, rhs.manufacturerModel)
    }

    private static func matches(_ lhs: String, _ rhs: String) -> Bool {
        lhs.trimmed.compare(rhs.trimmed, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }

    // MARK: - Version 1 migration

    /// Moves the data of app version 1's unencrypted database at `url` into this database,
    /// then deletes the old file. Does nothing if there is no file.
    ///
    /// The old file is only deleted after the data was saved encrypted. If anything fails,
    /// it stays in place and the migration runs again at the next launch. Because the
    /// import merges, persons and weapons that are already present are not duplicated.
    @discardableResult
    func migrateLegacyDatabase(at url: URL) throws -> ImportSummary? {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: url.path(percentEncoded: false)) else { return nil }

        var summary = ImportSummary()
        do {
            // Scoped so the old connection is closed before its file is deleted.
            let legacy = try SQLiteConnection(path: url.path(percentEncoded: false))
            // Read with `query`, not `userVersion`: that one returns 0 for a file that is no
            // database, which would make a damaged file look empty and get it deleted.
            let schemaVersion = try legacy.query("PRAGMA user_version").first?.integer("user_version") ?? 0
            if schemaVersion > 0 {
                let persons = try legacy.query("SELECT * FROM persons").map(Self.person(from:))
                let weapons = try legacy.query("SELECT * FROM weapons").map(Self.weapon(from:))
                summary = try importData(DataExport(persons: persons, weapons: weapons))
            }
        }

        for suffix in ["", "-journal", "-wal", "-shm"] {
            let file = URL(filePath: url.path(percentEncoded: false) + suffix)
            if fileManager.fileExists(atPath: file.path(percentEncoded: false)) {
                try fileManager.removeItem(at: file)
            }
        }
        return summary
    }

    // MARK: - Row mapping

    private static func person(from row: SQLRow) -> Person {
        Person(
            id: row.integer("id") ?? 0,
            lastName: row.text("last_name") ?? "",
            firstName: row.text("first_name") ?? "",
            street: row.text("street") ?? "",
            postalCode: row.text("postal_code") ?? "",
            city: row.text("city") ?? "",
            wbkNumber: row.text("wbk_number") ?? "",
            huntingLicenseNumber: row.text("hunting_license_number") ?? "",
            licenseIssuedOn: row.text("license_issued_on").flatMap(DateCoding.date(from:)) ?? .now,
            issuingAuthority: row.text("issuing_authority") ?? "",
            signaturePNG: row.blob("signature_png"),
            signatureBaseline: row.real("signature_baseline")
        )
    }

    private static func weapon(from row: SQLRow) -> Weapon {
        Weapon(
            id: row.integer("id") ?? 0,
            ownerID: row.integer("owner_id") ?? 0,
            kind: row.text("kind") ?? "",
            manufacturerModel: row.text("manufacturer_model") ?? "",
            caliber: row.text("caliber") ?? "",
            serialNumber: row.text("serial_number") ?? ""
        )
    }
}

nonisolated enum DatabaseOpenError: LocalizedError, Equatable {
    case keyMissing

    var errorDescription: String? {
        switch self {
        case .keyMissing:
            "Der Schlüssel der Datenbank fehlt im Schlüsselbund. Ohne ihn lässt sich die Datenbank nicht mehr entschlüsseln."
        }
    }
}

/// Stores calendar dates as ISO 8601 day strings ("2026-12-12") so they are
/// independent of time zones and readable in any SQLite browser.
nonisolated enum DateCoding {
    private static func makeFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }

    static func string(from date: Date) -> String {
        makeFormatter().string(from: date)
    }

    static func date(from string: String) -> Date? {
        makeFormatter().date(from: string)
    }
}
