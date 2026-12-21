import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// Exchange format for exporting and importing all persons and weapons as JSON.
///
/// Weapons are nested under their owner, so the file needs no internal row ids and can be
/// read (and, if necessary, edited) in any text editor. Signatures are embedded as Base64 PNG.
nonisolated struct DataExport: Codable, Equatable, Sendable {
    static let formatIdentifier = "de.leihschein.export"
    static let currentVersion = 1

    var format: String = DataExport.formatIdentifier
    var version: Int = DataExport.currentVersion
    var exportedAt: Date
    var persons: [PersonRecord]

    struct PersonRecord: Codable, Equatable, Sendable {
        var lastName: String
        var firstName: String
        var street: String
        var postalCode: String
        var city: String
        var wbkNumber: String?
        var huntingLicenseNumber: String
        /// Calendar day as "yyyy-MM-dd", independent of time zones.
        var licenseIssuedOn: String
        var issuingAuthority: String
        var signaturePNG: Data?
        var signatureBaseline: Double?
        var weapons: [WeaponRecord]
    }

    struct WeaponRecord: Codable, Equatable, Sendable {
        var kind: String
        var manufacturerModel: String
        var caliber: String
        var serialNumber: String
    }

    init(persons: [Person], weapons: [Weapon], exportedAt: Date = .now) {
        self.exportedAt = exportedAt
        self.persons = persons.map { person in
            PersonRecord(
                lastName: person.lastName,
                firstName: person.firstName,
                street: person.street,
                postalCode: person.postalCode,
                city: person.city,
                wbkNumber: person.wbkNumber.isEmpty ? nil : person.wbkNumber,
                huntingLicenseNumber: person.huntingLicenseNumber,
                licenseIssuedOn: DateCoding.string(from: person.licenseIssuedOn),
                issuingAuthority: person.issuingAuthority,
                signaturePNG: person.signaturePNG,
                signatureBaseline: person.signaturePNG == nil ? nil : person.signatureBaseline,
                weapons: weapons.filter { $0.ownerID == person.id }.map { weapon in
                    WeaponRecord(
                        kind: weapon.kind,
                        manufacturerModel: weapon.manufacturerModel,
                        caliber: weapon.caliber,
                        serialNumber: weapon.serialNumber
                    )
                }
            )
        }
    }

    // MARK: - Coding

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    static func decode(from data: Data) throws -> DataExport {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let export: DataExport
        do {
            export = try decoder.decode(DataExport.self, from: data)
        } catch {
            throw DataExchangeError.unreadableFile
        }
        guard export.format == formatIdentifier else { throw DataExchangeError.unreadableFile }
        guard export.version <= currentVersion else { throw DataExchangeError.newerVersion }
        for record in export.persons where DateCoding.date(from: record.licenseIssuedOn) == nil {
            throw DataExchangeError.invalidDate(record.licenseIssuedOn)
        }
        return export
    }

    /// Suggested file name, e.g. "Leihschein-App-Daten 2026-12-21.json".
    static func suggestedFileName(for date: Date = .now) -> String {
        "Leihschein-App-Daten \(DateCoding.string(from: date))"
    }
}

nonisolated extension DataExport.PersonRecord {
    func person() -> Person {
        Person(
            lastName: lastName,
            firstName: firstName,
            street: street,
            postalCode: postalCode,
            city: city,
            wbkNumber: wbkNumber ?? "",
            huntingLicenseNumber: huntingLicenseNumber,
            licenseIssuedOn: DateCoding.date(from: licenseIssuedOn) ?? .now,
            issuingAuthority: issuingAuthority,
            signaturePNG: signaturePNG,
            signatureBaseline: signaturePNG == nil ? nil : signatureBaseline
        )
    }
}

nonisolated extension DataExport.WeaponRecord {
    func weapon(ownerID: Int64) -> Weapon {
        Weapon(
            ownerID: ownerID,
            kind: kind,
            manufacturerModel: manufacturerModel,
            caliber: caliber,
            serialNumber: serialNumber
        )
    }
}

nonisolated enum DataExchangeError: LocalizedError, Equatable {
    case unreadableFile
    case newerVersion
    case invalidDate(String)

    var errorDescription: String? {
        switch self {
        case .unreadableFile:
            "Die Datei ist keine gültige Leihschein-Exportdatei."
        case .newerVersion:
            "Die Datei wurde mit einer neueren Version von Leihschein erstellt. Bitte aktualisiere die App."
        case .invalidDate(let value):
            "Die Datei enthält ein ungültiges Datum („\(value)“)."
        }
    }
}

/// What an import changed, shown to the user afterwards.
nonisolated struct ImportSummary: Equatable, Sendable {
    var addedPersons = 0
    var existingPersons = 0
    var addedWeapons = 0
    var existingWeapons = 0

    var message: String {
        var lines = [
            "\(count(addedPersons, "Person", "Personen")) und \(count(addedWeapons, "Waffe", "Waffen")) hinzugefügt."
        ]
        if existingPersons > 0 || existingWeapons > 0 {
            lines.append(
                "Bereits vorhanden und übersprungen: \(count(existingPersons, "Person", "Personen")), "
                    + "\(count(existingWeapons, "Waffe", "Waffen"))."
            )
        }
        return lines.joined(separator: "\n")
    }

    private func count(_ value: Int, _ singular: String, _ plural: String) -> String {
        "\(value) \(value == 1 ? singular : plural)"
    }
}

/// Wraps the export JSON for SwiftUI's `fileExporter`.
struct DataExportDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.json]

    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

extension Notification.Name {
    static let exportData = Notification.Name("de.leihschein.exportData")
    static let importData = Notification.Name("de.leihschein.importData")
}
