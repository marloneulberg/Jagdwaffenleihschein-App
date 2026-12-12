import Foundation

/// A person who can act as lender or borrower on a loan form.
///
/// The fields mirror the "Leihgeber" / "Leihnehmer" sections of the
/// DJV loan form template.
nonisolated struct Person: Identifiable, Hashable, Sendable {
    /// SQLite row id. `0` means the person has not been saved yet.
    var id: Int64 = 0
    var lastName: String = ""
    var firstName: String = ""
    /// Street and house number.
    var street: String = ""
    var postalCode: String = ""
    var city: String = ""
    /// Firearms ownership card number ("WBK-Nummer"). Optional, empty if none.
    var wbkNumber: String = ""
    var huntingLicenseNumber: String = ""
    var licenseIssuedOn: Date = .now
    var issuingAuthority: String = ""
    /// Optional signature image, normalized to PNG.
    var signaturePNG: Data?
    /// Where the signature's writing line is, as a fraction of the image height from the top
    /// (0 = top, 1 = bottom). Descenders such as in "g" hang below it. Nil = detect automatically.
    var signatureBaseline: Double?

    var isPersisted: Bool { id != 0 }

    /// The stored baseline, or an automatically detected one for older signatures.
    var effectiveSignatureBaseline: Double? {
        guard let signaturePNG else { return nil }
        if let signatureBaseline { return signatureBaseline }
        return SignatureImage.cgImage(from: signaturePNG).map(SignatureImage.detectBaseline(in:))
    }

    /// "Lastname, Firstname", as expected by the form's "Name, Vorname" field.
    var formalName: String {
        [lastName, firstName]
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }

    /// "Firstname Lastname", used in lists.
    var displayName: String {
        [firstName, lastName]
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    var postalCodeAndCity: String {
        [postalCode, city]
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// Whether all mandatory fields are filled in.
    var isValid: Bool {
        [lastName, firstName, street, postalCode, city, huntingLicenseNumber, issuingAuthority]
            .allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// Returns a copy with surrounding whitespace removed from all text fields.
    func trimmed() -> Person {
        var copy = self
        copy.lastName = lastName.trimmed
        copy.firstName = firstName.trimmed
        copy.street = street.trimmed
        copy.postalCode = postalCode.trimmed
        copy.city = city.trimmed
        copy.wbkNumber = wbkNumber.trimmed
        copy.huntingLicenseNumber = huntingLicenseNumber.trimmed
        copy.issuingAuthority = issuingAuthority.trimmed
        return copy
    }
}

nonisolated extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
