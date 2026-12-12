import Foundation
import Testing
@testable import Leihschein

struct AppDatabaseTests {
    private func makeDatabase() throws -> AppDatabase {
        try AppDatabase(url: nil)
    }

    @Test func insertAndFetchPerson() throws {
        let database = try makeDatabase()
        let saved = try database.save(Person.sample(lastName: "  Mustermann "))

        #expect(saved.isPersisted)
        let persons = try database.fetchPersons()
        #expect(persons.count == 1)
        #expect(persons[0].lastName == "Mustermann")
        #expect(persons[0] == saved)
    }

    @Test func emptyWBKNumberIsStoredAsNullAndReadBackAsEmpty() throws {
        let database = try makeDatabase()
        var person = Person.sample()
        person.wbkNumber = "   "
        try database.save(person)

        #expect(try database.fetchPersons().first?.wbkNumber == "")
    }

    @Test func licenseDateRoundTripsAsCalendarDay() throws {
        let database = try makeDatabase()
        var person = Person.sample()
        person.licenseIssuedOn = try #require(DateCoding.date(from: "2019-04-01"))
        try database.save(person)

        let fetched = try #require(try database.fetchPersons().first)
        #expect(DateCoding.string(from: fetched.licenseIssuedOn) == "2019-04-01")
    }

    @Test func signatureRoundTrips() throws {
        let database = try makeDatabase()
        var person = Person.sample()
        person.signaturePNG = Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0x01])
        try database.save(person)

        #expect(try database.fetchPersons().first?.signaturePNG == person.signaturePNG)
    }

    @Test func signatureBaselineRoundTripsAndIsClearedWithTheSignature() throws {
        let database = try makeDatabase()
        var person = Person.sample()
        person.signaturePNG = Data([1, 2, 3])
        person.signatureBaseline = 0.72
        person = try database.save(person)
        #expect(try database.fetchPersons().first?.signatureBaseline == 0.72)

        person.signaturePNG = nil
        try database.save(person)
        #expect(try database.fetchPersons().first?.signatureBaseline == nil)
    }

    @Test func version1DatabaseIsMigratedWithoutLosingData() throws {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "leihschein-migration-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }

        // Create a database exactly as version 1 of the app did.
        do {
            let connection = try SQLiteConnection(path: url.path(percentEncoded: false))
            try connection.execute("""
                CREATE TABLE persons (
                    id INTEGER PRIMARY KEY AUTOINCREMENT, last_name TEXT NOT NULL,
                    first_name TEXT NOT NULL, street TEXT NOT NULL, postal_code TEXT NOT NULL,
                    city TEXT NOT NULL, wbk_number TEXT, hunting_license_number TEXT NOT NULL,
                    license_issued_on TEXT NOT NULL, issuing_authority TEXT NOT NULL,
                    signature_png BLOB
                );
                CREATE TABLE weapons (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    owner_id INTEGER NOT NULL REFERENCES persons(id) ON DELETE CASCADE,
                    kind TEXT NOT NULL, manufacturer_model TEXT NOT NULL,
                    caliber TEXT NOT NULL, serial_number TEXT NOT NULL
                );
                INSERT INTO persons VALUES (1, 'Alt', 'Anna', 'Weg 1', '11111', 'Ort', NULL,
                                            'JS-1', '2020-01-01', 'Amt', X'0102');
                PRAGMA user_version = 1;
                """)
        }

        let database = try AppDatabase(url: url)
        let person = try #require(try database.fetchPersons().first)
        #expect(person.lastName == "Alt")
        #expect(person.signaturePNG == Data([1, 2]))
        #expect(person.signatureBaseline == nil)

        var updated = person
        updated.signatureBaseline = 0.8
        try database.save(updated)
        #expect(try database.fetchPersons().first?.signatureBaseline == 0.8)
    }

    @Test func updatePerson() throws {
        let database = try makeDatabase()
        var person = try database.save(Person.sample())
        person.city = "Hamburg"
        person.signaturePNG = nil
        try database.save(person)

        let persons = try database.fetchPersons()
        #expect(persons.count == 1)
        #expect(persons[0].city == "Hamburg")
    }

    @Test func personsAreSortedByLastThenFirstName() throws {
        let database = try makeDatabase()
        try database.save(Person.sample(lastName: "Zimmermann", firstName: "Anna"))
        try database.save(Person.sample(lastName: "Ährlich", firstName: "Bernd"))
        try database.save(Person.sample(lastName: "Becker", firstName: "Zoe"))
        try database.save(Person.sample(lastName: "Becker", firstName: "Adam"))

        let names = try database.fetchPersons().map(\.formalName)
        #expect(names == ["Ährlich, Bernd", "Becker, Adam", "Becker, Zoe", "Zimmermann, Anna"])
    }

    @Test func weaponsBelongToOwnerAndAreDeletedWithThem() throws {
        let database = try makeDatabase()
        let owner = try database.save(Person.sample())
        let other = try database.save(Person.sample(lastName: "Schmidt"))
        var weapon = try database.save(Weapon.sample(ownerID: owner.id))
        try database.save(Weapon.sample(ownerID: other.id))

        weapon.caliber = ".308 Win."
        try database.save(weapon)
        #expect(try database.fetchWeapons().first { $0.id == weapon.id }?.caliber == ".308 Win.")

        try database.deletePerson(id: owner.id)
        let remaining = try database.fetchWeapons()
        #expect(remaining.count == 1)
        #expect(remaining[0].ownerID == other.id)
    }

    @Test func deleteWeapon() throws {
        let database = try makeDatabase()
        let owner = try database.save(Person.sample())
        let weapon = try database.save(Weapon.sample(ownerID: owner.id))

        try database.deleteWeapon(id: weapon.id)
        #expect(try database.fetchWeapons().isEmpty)
    }

    @Test func weaponForUnknownOwnerIsRejected() throws {
        let database = try makeDatabase()
        #expect(throws: SQLiteError.self) {
            try database.save(Weapon.sample(ownerID: 999))
        }
    }

    @Test func reopeningFileDatabaseKeepsData() throws {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "leihschein-test-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }

        do {
            let database = try AppDatabase(url: url)
            try database.save(Person.sample())
        }
        let reopened = try AppDatabase(url: url)
        #expect(try reopened.fetchPersons().count == 1)
    }
}

extension Person {
    static func sample(lastName: String = "Mustermann", firstName: String = "Max") -> Person {
        Person(
            lastName: lastName,
            firstName: firstName,
            street: "Waldweg 12",
            postalCode: "12345",
            city: "Musterstadt",
            wbkNumber: "WBK-4711",
            huntingLicenseNumber: "JS-0815",
            licenseIssuedOn: DateCoding.date(from: "2020-03-15")!,
            issuingAuthority: "Landratsamt Musterkreis"
        )
    }
}

extension Weapon {
    static func sample(ownerID: Int64) -> Weapon {
        Weapon(
            ownerID: ownerID,
            kind: "Repetierbüchse",
            manufacturerModel: "Sauer 404",
            caliber: "8x57 IS",
            serialNumber: "S123456"
        )
    }
}
