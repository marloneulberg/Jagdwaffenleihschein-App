import CryptoKit
import Foundation
import PDFKit

/// The DJV form template ("Musterformular zur Waffenausleihe").
///
/// The form belongs to the Deutscher Jagdverband, so it is not shipped with the app.
/// It is downloaded once from the DJV website, or chosen by the user, checked and then
/// stored next to the database.
nonisolated enum FormTemplate {
    /// Where the DJV publishes the form.
    static let downloadURL = URL(string: "https://www.jagdverband.de/sites/default/files/2018-11_Vordruck_Musterformular_Waffenausleihe.pdf")!

    /// The DJV page that lists the form, for users who download it by hand.
    static let downloadsPageURL = URL(string: "https://www.jagdverband.de/downloads/jagdpraxis-downloads")!

    /// SHA-256 checksums of the template versions the layout was checked against.
    static let knownChecksums: Set<String> = [
        "8db75dbf1e3df8f193e435de4aab54460c29a9c5662bc1bd35e9f869482e256a",
    ]

    /// Result of checking a template.
    enum Check: Equatable, Sendable {
        /// A version the layout was checked against.
        case known
        /// All form fields are present, but the file differs from every known version.
        case unknownVersion
    }

    enum TemplateError: LocalizedError {
        case notAPDF
        case missingFields([String])
        case downloadFailed(statusCode: Int)

        var errorDescription: String? {
            switch self {
            case .notAPDF:
                "Die Datei ist kein lesbares PDF."
            case .missingFields(let names):
                "Die Datei ist nicht das Musterformular zur Waffenausleihe, oder der DJV hat es geändert. "
                    + "Es fehlen die Formularfelder: \(names.joined(separator: ", "))."
            case .downloadFailed(let statusCode):
                "Die Vorlage konnte nicht von der DJV-Website geladen werden (HTTP \(statusCode)). "
                    + "Lade sie von Hand herunter und wähle sie mit „PDF auswählen …“ aus."
            }
        }
    }

    /// Where the template is stored once it is set up.
    static func storageURL() throws -> URL {
        try AppDatabase.defaultURL()
            .deletingLastPathComponent()
            .appending(path: "Waffenausleihe_Vorlage.pdf")
    }

    /// The stored template, or nil if none has been set up yet.
    static var installedURL: URL? {
        guard let url = try? storageURL(),
              FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
        else { return nil }
        return url
    }

    /// Checks that `data` is a PDF with all form fields the renderer fills in.
    static func check(_ data: Data) throws -> Check {
        guard let document = PDFDocument(data: data), let page = document.page(at: 0) else {
            throw TemplateError.notAPDF
        }
        let names = Set(page.annotations.compactMap(\.fieldName))
        let missing = LoanFormRenderer.Field.allCases.map(\.rawValue).filter { !names.contains($0) }
        guard missing.isEmpty else { throw TemplateError.missingFields(missing) }

        return knownChecksums.contains(checksum(of: data)) ? .known : .unknownVersion
    }

    static func checksum(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Checks and stores a template, replacing any earlier one.
    @discardableResult
    static func install(_ data: Data) throws -> Check {
        let result = try check(data)
        try data.write(to: try storageURL(), options: .atomic)
        return result
    }

    /// Downloads the template from the DJV website, then checks and stores it.
    static func download() async throws -> Check {
        let (data, response) = try await URLSession.shared.data(from: downloadURL)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw TemplateError.downloadFailed(statusCode: http.statusCode)
        }
        return try install(data)
    }

    /// Checks and stores a template file the user picked.
    static func importFile(at url: URL) throws -> Check {
        let isAccessing = url.startAccessingSecurityScopedResource()
        defer { if isAccessing { url.stopAccessingSecurityScopedResource() } }
        return try install(try Data(contentsOf: url))
    }
}

extension Notification.Name {
    /// Posted by the menu command that opens the template setup.
    static let showTemplateSetup = Notification.Name("de.leihschein.showTemplateSetup")
}
