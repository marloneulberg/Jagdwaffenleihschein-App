import Foundation
import Testing
@testable import Leihschein

struct DataExchangeTests {
    /// A database with two persons, one weapon and a signature.
    private func makeFilledDatabase() throws -> AppDatabase {
        let database = try AppDatabase(url: nil)
        var lender = Person.sample(lastName: "Mustermann")
        lender.wbkNumber = ""
        lender.signaturePNG = Data([0x89, 0x50, 0x4E, 0x47])
        lender.signatureBaseline = 0.75
        let savedLender = try database.save(lender)
        try database.save(Person.sample(lastName: "Becker", firstName: "Jana"))
        try database.save(Weapon.sample(ownerID: savedLender.id))
        return database
    }

    private func export(_ database: AppDatabase) throws -> Data {
        try DataExport(persons: database.fetchPersons(), weapons: database.fetchWeapons()).encoded()
    }

    @Test func exportImportRoundTripsAllData() throws {
        let source = try makeFilledDatabase()
        let target = try AppDatabase(url: nil)

        let summary = try target.importData(DataExport.decode(from: export(source)))

        #expect(summary == ImportSummary(addedPersons: 2, existingPersons: 0, addedWeapons: 1, existingWeapons: 0))
        let strip: (Person) -> Person = { var copy = $0; copy.id = 0; return copy }
        #expect(try target.fetchPersons().map(strip) == source.fetchPersons().map(strip))

        let lender = try #require(try target.fetchPersons().first { $0.lastName == "Mustermann" })
        let weapons = try target.fetchWeapons()
        #expect(weapons.count == 1)
        #expect(weapons.first?.ownerID == lender.id)
        #expect(weapons.first?.serialNumber == "S123456")
    }

    @Test func importingTheSameFileTwiceAddsNothing() throws {
        let database = try makeFilledDatabase()
        let summary = try database.importData(DataExport.decode(from: export(database)))

        #expect(summary == ImportSummary(addedPersons: 0, existingPersons: 2, addedWeapons: 0, existingWeapons: 1))
        #expect(try database.fetchPersons().count == 2)
        #expect(try database.fetchWeapons().count == 1)
    }

    @Test func missingWeaponsAreAddedToExistingPerson() throws {
        let source = try makeFilledDatabase()
        let target = try AppDatabase(url: nil)
        try target.save(Person.sample(lastName: "Mustermann"))

        let summary = try target.importData(DataExport.decode(from: export(source)))

        #expect(summary == ImportSummary(addedPersons: 1, existingPersons: 1, addedWeapons: 1, existingWeapons: 0))
        #expect(try target.fetchPersons().count == 2)
    }

    @Test func exportIsReadableJSON() throws {
        let json = try #require(String(data: export(makeFilledDatabase()), encoding: .utf8))

        #expect(json.contains("\"format\" : \"de.leihschein.export\""))
        #expect(json.contains("\"licenseIssuedOn\" : \"2020-03-15\""))
        #expect(json.contains("\"serialNumber\" : \"S123456\""))
    }

    @Test func rejectsForeignAndNewerFiles() throws {
        #expect(throws: DataExchangeError.unreadableFile) {
            try DataExport.decode(from: Data("{\"hello\": 1}".utf8))
        }

        var newer = DataExport(persons: [], weapons: [])
        newer.version = DataExport.currentVersion + 1
        let data = try newer.encoded()
        #expect(throws: DataExchangeError.newerVersion) {
            try DataExport.decode(from: data)
        }
    }

    @Test func storeReportsInvalidFileAsError() throws {
        let store = PersonStore(database: try AppDatabase(url: nil))

        #expect(store.importData(Data("kein json".utf8)) == nil)
        #expect(store.errorMessage == DataExchangeError.unreadableFile.errorDescription)
    }
}
