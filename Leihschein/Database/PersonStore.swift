import Foundation
import Observation

/// Observable in-memory view of the database that the UI binds to.
///
/// Every mutation is written to SQLite first and then reflected in memory.
@Observable
final class PersonStore {
    private let database: AppDatabase

    private(set) var persons: [Person] = []
    private(set) var weapons: [Weapon] = []

    /// Last error message, shown to the user as an alert.
    var errorMessage: String?

    init(database: AppDatabase) {
        self.database = database
        reload()
    }

    func reload() {
        perform {
            persons = try database.fetchPersons()
            weapons = try database.fetchWeapons()
        }
    }

    // MARK: - Queries

    func person(withID id: Int64?) -> Person? {
        guard let id else { return nil }
        return persons.first { $0.id == id }
    }

    func weapons(ownedBy personID: Int64?) -> [Weapon] {
        guard let personID else { return [] }
        return weapons.filter { $0.ownerID == personID }
    }

    func weapon(withID id: Int64?) -> Weapon? {
        guard let id else { return nil }
        return weapons.first { $0.id == id }
    }

    // MARK: - Mutations

    /// Saves the person and returns the stored version, or nil on failure.
    @discardableResult
    func save(_ person: Person) -> Person? {
        perform {
            let saved = try database.save(person)
            persons = try database.fetchPersons()
            return saved
        }
    }

    func deletePerson(id: Int64) {
        perform {
            try database.deletePerson(id: id)
            persons.removeAll { $0.id == id }
            weapons.removeAll { $0.ownerID == id }
        }
    }

    @discardableResult
    func save(_ weapon: Weapon) -> Weapon? {
        perform {
            let saved = try database.save(weapon)
            weapons = try database.fetchWeapons()
            return saved
        }
    }

    func deleteWeapon(id: Int64) {
        perform {
            try database.deleteWeapon(id: id)
            weapons.removeAll { $0.id == id }
        }
    }

    // MARK: - Import & export

    /// All persons and weapons as JSON, or nil on failure.
    func exportData() -> Data? {
        perform {
            try DataExport(persons: database.fetchPersons(), weapons: database.fetchWeapons()).encoded()
        }
    }

    /// Merges the JSON export into the database and returns what was added, or nil on failure.
    @discardableResult
    func importData(_ data: Data) -> ImportSummary? {
        perform {
            let summary = try database.importData(DataExport.decode(from: data))
            persons = try database.fetchPersons()
            weapons = try database.fetchWeapons()
            return summary
        }
    }

    // MARK: - Private

    @discardableResult
    private func perform<T>(_ action: () throws -> T) -> T? {
        do {
            return try action()
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }
}
