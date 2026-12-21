import Foundation

/// Persistence for persons and their weapons, backed by a local SQLite file.
nonisolated final class AppDatabase {
    private let connection: SQLiteConnection

    /// Opens the database at `url`, or an in-memory database when `url` is nil.
    init(url: URL?) throws {
        connection = try SQLiteConnection(path: url?.path(percentEncoded: false) ?? ":memory:")
        try migrate()
    }

    /// Location of the app's database file.
    ///
    /// The file lives in `~/Library/Application Support/<bundle id>/` (on iOS inside the
    /// app container). On macOS it therefore survives moving the app to the Trash, while
    /// uninstallers such as AppCleaner find and remove it via the bundle identifier.
    static func defaultURL() throws -> URL {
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
        return folder.appending(path: "Leihschein.sqlite")
    }

    // MARK: - Schema

    /// Applies all migrations newer than the stored schema version.
    private func migrate() throws {
        let migrations: [String] = [
            // Version 1: initial schema.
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
                signature_png BLOB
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
            // Version 2: baseline of the signature image, so descenders can hang below the line.
            """
            ALTER TABLE persons ADD COLUMN signature_baseline REAL;
            """,
        ]

        let currentVersion = connection.userVersion
        guard currentVersion < migrations.count else { return }

        try connection.transaction {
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

    /// Deletes the person together with all of their weapons.
    func deletePerson(id: Int64) throws {
        try connection.run("DELETE FROM persons WHERE id = ?", [.integer(id)])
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

    func deleteWeapon(id: Int64) throws {
        try connection.run("DELETE FROM weapons WHERE id = ?", [.integer(id)])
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
        try connection.transaction {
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
