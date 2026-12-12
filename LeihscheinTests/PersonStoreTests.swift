import Foundation
import PDFKit
import Testing
@testable import Leihschein

struct PersonStoreTests {
    @Test func savingAndDeletingKeepsMemoryInSyncWithDatabase() throws {
        let database = try AppDatabase(url: nil)
        let store = PersonStore(database: database)

        let lender = try #require(store.save(Person.sample(lastName: "Mustermann")))
        let borrower = try #require(store.save(Person.sample(lastName: "Becker")))
        let weapon = try #require(store.save(Weapon.sample(ownerID: lender.id)))

        #expect(store.persons.map(\.lastName) == ["Becker", "Mustermann"])
        #expect(store.weapons(ownedBy: lender.id) == [weapon])
        #expect(store.weapons(ownedBy: borrower.id).isEmpty)

        store.deletePerson(id: lender.id)
        #expect(store.persons.map(\.id) == [borrower.id])
        #expect(store.weapons.isEmpty)
        #expect(try database.fetchWeapons().isEmpty)
        #expect(store.errorMessage == nil)
    }

    @Test func failedSaveReportsAnError() throws {
        let store = PersonStore(database: try AppDatabase(url: nil))

        #expect(store.save(Weapon.sample(ownerID: 42)) == nil)
        #expect(store.errorMessage != nil)
    }

    @Test(.enabled(if: TemplateFixture.isAvailable))
    func endToEndLoanFormFromStoredData() throws {
        let store = PersonStore(database: try AppDatabase(url: nil))
        let lender = try #require(store.save(Person.sample(lastName: "Mustermann")))
        let borrower = try #require(store.save(Person.sample(lastName: "Becker", firstName: "Jana")))
        let weapon = try #require(store.save(Weapon.sample(ownerID: lender.id)))

        let form = LoanForm(weapon: weapon, lender: lender, borrower: borrower, handoverDate: .now)
        let data = try LoanFormRenderer.render(form, templateURL: TemplateFixture.url)
        let page = try #require(PDFDocument(data: data)?.page(at: 0))
        let values = page.annotations.compactMap(\.widgetStringValue)

        #expect(values.contains("Becker, Jana"))
        #expect(values.contains(GermanDate.string(from: .now)))
    }
}
