import CoreGraphics
import Foundation
import PDFKit

#if canImport(AppKit)
import AppKit
private typealias PlatformFont = NSFont
private typealias PlatformColor = NSColor
#else
import UIKit
private typealias PlatformFont = UIFont
private typealias PlatformColor = UIColor
#endif

/// Everything needed to fill in one loan form.
nonisolated struct LoanForm: Sendable {
    var weapon: Weapon
    var lender: Person
    var borrower: Person
    var handoverDate: Date
    var remarks: String = ""
    /// Whether stored signature images are placed in the signature boxes.
    var includesSignatures: Bool = true
}

/// Fills the bundled DJV template ("Musterformular zur Waffenausleihe") and
/// returns a flattened, single-page PDF.
nonisolated enum LoanFormRenderer {
    /// AcroForm field names of the template, in reading order.
    enum Field: String, CaseIterable, Sendable {
        case weaponKind = "Textfeld 1"
        case weaponManufacturerModel = "Textfeld 2"
        case weaponCaliber = "Textfeld 3"
        case weaponSerialNumber = "Textfeld 4"

        case lenderName = "Textfeld 5"
        case lenderStreet = "Textfeld 6"
        case lenderPostalCodeCity = "Textfeld 7"
        case borrowerName = "Textfeld 8"
        case borrowerStreet = "Textfeld 9"
        case borrowerPostalCodeCity = "Textfeld 10"

        case lenderWBKNumber = "Textfeld 11"
        case lenderHuntingLicenseNumber = "Textfeld 12"
        case lenderLicenseIssuedOn = "Textfeld 13"
        case lenderIssuingAuthority = "Textfeld 14"
        case borrowerWBKNumber = "Textfeld 15"
        case borrowerHuntingLicenseNumber = "Textfeld 16"
        case borrowerLicenseIssuedOn = "Textfeld 17"
        case borrowerIssuingAuthority = "Textfeld 18"

        case handoverDate = "Textfeld 19"
        case remarks = "Textfeld 20"
    }

    enum RenderError: LocalizedError {
        case templateMissing
        case templateUnreadable

        var errorDescription: String? {
            switch self {
            case .templateMissing: "Die PDF-Vorlage wurde im App-Paket nicht gefunden."
            case .templateUnreadable: "Die PDF-Vorlage konnte nicht gelesen werden."
            }
        }
    }

    /// Areas above the signature lines, in PDF points (origin bottom left).
    static let lenderSignatureRect = CGRect(x: 62, y: 151, width: 220, height: 42)
    static let borrowerSignatureRect = CGRect(x: 314, y: 151, width: 220, height: 42)

    private static let fieldFontSize: CGFloat = 10
    private static let remarksFontSize: CGFloat = 9

    static var bundledTemplateURL: URL? {
        Bundle.main.url(forResource: "Waffenausleihe_Vorlage", withExtension: "pdf")
    }

    /// The text that goes into each form field.
    static func fieldValues(for form: LoanForm) -> [Field: String] {
        let lender = form.lender.trimmed()
        let borrower = form.borrower.trimmed()
        let weapon = form.weapon.trimmed()

        return [
            .weaponKind: weapon.kind,
            .weaponManufacturerModel: weapon.manufacturerModel,
            .weaponCaliber: weapon.caliber,
            .weaponSerialNumber: weapon.serialNumber,

            .lenderName: lender.formalName,
            .lenderStreet: lender.street,
            .lenderPostalCodeCity: lender.postalCodeAndCity,
            .borrowerName: borrower.formalName,
            .borrowerStreet: borrower.street,
            .borrowerPostalCodeCity: borrower.postalCodeAndCity,

            .lenderWBKNumber: lender.wbkNumber,
            .lenderHuntingLicenseNumber: lender.huntingLicenseNumber,
            .lenderLicenseIssuedOn: GermanDate.string(from: lender.licenseIssuedOn),
            .lenderIssuingAuthority: lender.issuingAuthority,
            .borrowerWBKNumber: borrower.wbkNumber,
            .borrowerHuntingLicenseNumber: borrower.huntingLicenseNumber,
            .borrowerLicenseIssuedOn: GermanDate.string(from: borrower.licenseIssuedOn),
            .borrowerIssuingAuthority: borrower.issuingAuthority,

            .handoverDate: GermanDate.string(from: form.handoverDate),
            .remarks: form.remarks.trimmed,
        ]
    }

    /// Renders the filled form. The result contains no editable fields.
    static func render(_ form: LoanForm, templateURL: URL? = bundledTemplateURL) throws -> Data {
        guard let templateURL else { throw RenderError.templateMissing }
        guard let document = PDFDocument(url: templateURL), let page = document.page(at: 0) else {
            throw RenderError.templateUnreadable
        }

        // A page must not outlive its document while drawing, so keep the document alive
        // until rendering has finished.
        return try withExtendedLifetime(document) {
            try render(form, on: page)
        }
    }

    private static func render(_ form: LoanForm, on page: PDFPage) throws -> Data {
        fill(page, with: fieldValues(for: form))

        let output = NSMutableData()
        var mediaBox = page.bounds(for: .mediaBox)
        let info: [CFString: Any] = [
            kCGPDFContextTitle: "Leihschein",
            kCGPDFContextCreator: "Leihschein",
        ]
        guard let consumer = CGDataConsumer(data: output as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, info as CFDictionary)
        else { throw RenderError.templateUnreadable }

        context.beginPDFPage(nil)
        // Drawing the page also draws the widget annotations with their new values,
        // which flattens the form into static content.
        page.draw(with: .mediaBox, to: context)

        if form.includesSignatures {
            draw(signature: form.lender.signaturePNG, in: lenderSignatureRect, context: context)
            draw(signature: form.borrower.signaturePNG, in: borrowerSignatureRect, context: context)
        }

        context.endPDFPage()
        context.closePDF()
        return output as Data
    }

    /// File name suggestion, e.g. "Leihschein_Mustermann_an_Schmidt_2026-12-12.pdf".
    static func suggestedFileName(for form: LoanForm) -> String {
        let parts = [
            "Leihschein",
            form.lender.lastName.trimmed,
            "an",
            form.borrower.lastName.trimmed,
            DateCoding.string(from: form.handoverDate),
        ]
        let name = parts.filter { !$0.isEmpty }.joined(separator: "_")
        let forbidden = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let sanitized = name.components(separatedBy: forbidden).joined(separator: "-")
        return sanitized + ".pdf"
    }

    // MARK: - Private

    private static func fill(_ page: PDFPage, with values: [Field: String]) {
        for annotation in page.annotations {
            guard let name = annotation.fieldName, let field = Field(rawValue: name) else { continue }
            let isRemarks = field == .remarks
            annotation.font = PlatformFont(name: "Helvetica", size: isRemarks ? remarksFontSize : fieldFontSize)
                ?? PlatformFont.systemFont(ofSize: isRemarks ? remarksFontSize : fieldFontSize)
            annotation.fontColor = PlatformColor.black
            annotation.isMultiline = isRemarks
            annotation.widgetStringValue = values[field] ?? ""
        }
    }

    /// Draws the signature scaled to fit, left aligned and resting on the signature line.
    private static func draw(signature pngData: Data?, in rect: CGRect, context: CGContext) {
        guard let pngData, let image = SignatureImage.cgImage(from: pngData),
              image.width > 0, image.height > 0 else { return }

        let scale = min(rect.width / CGFloat(image.width), rect.height / CGFloat(image.height))
        let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        let target = CGRect(origin: CGPoint(x: rect.minX, y: rect.minY), size: size)

        context.saveGState()
        context.interpolationQuality = .high
        context.draw(image, in: target)
        context.restoreGState()
    }
}
