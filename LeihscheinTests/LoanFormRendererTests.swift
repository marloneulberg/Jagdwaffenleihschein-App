import Foundation
import PDFKit
import Testing
@testable import Leihschein

struct LoanFormRendererTests {
    private func makeForm() throws -> LoanForm {
        var lender = Person.sample(lastName: "Mustermann", firstName: "Max")
        lender.id = 1
        var borrower = Person.sample(lastName: "Schmidt", firstName: "Erika")
        borrower.id = 2
        borrower.street = "Am Hochsitz 3"
        borrower.postalCode = "54321"
        borrower.city = "Jagdhausen"
        borrower.wbkNumber = ""
        borrower.huntingLicenseNumber = "JS-2222"
        borrower.issuingAuthority = "Stadt Jagdhausen"

        return LoanForm(
            weapon: Weapon.sample(ownerID: lender.id),
            lender: lender,
            borrower: borrower,
            handoverDate: try #require(DateCoding.date(from: "2026-12-12")),
            remarks: "Für die Drückjagd am Wochenende."
        )
    }

    @Test func templateIsBundledAndHasAllFields() throws {
        let url = try #require(LoanFormRenderer.bundledTemplateURL)
        let page = try #require(PDFDocument(url: url)?.page(at: 0))
        let names = Set(page.annotations.compactMap(\.fieldName))

        for field in LoanFormRenderer.Field.allCases {
            #expect(names.contains(field.rawValue), "Missing field \(field.rawValue)")
        }
    }

    @Test func fieldValuesMapPersonsWeaponAndDates() throws {
        let values = LoanFormRenderer.fieldValues(for: try makeForm())

        #expect(values[.weaponKind] == "Repetierbüchse")
        #expect(values[.weaponManufacturerModel] == "Sauer 404")
        #expect(values[.lenderName] == "Mustermann, Max")
        #expect(values[.lenderPostalCodeCity] == "12345 Musterstadt")
        #expect(values[.lenderLicenseIssuedOn] == "15.03.2020")
        #expect(values[.borrowerName] == "Schmidt, Erika")
        #expect(values[.borrowerStreet] == "Am Hochsitz 3")
        #expect(values[.borrowerWBKNumber] == "")
        #expect(values[.handoverDate] == "12.12.2026")
        #expect(values[.remarks] == "Für die Drückjagd am Wochenende.")
        #expect(values.count == LoanFormRenderer.Field.allCases.count)
    }

    @Test func renderedPDFIsFlatAndContainsTheValues() throws {
        let data = try LoanFormRenderer.render(try makeForm())
        let document = try #require(PDFDocument(data: data))
        let page = try #require(document.page(at: 0))

        #expect(document.pageCount == 1)
        #expect(page.annotations.isEmpty)

        let text = try #require(page.string)
        for expected in ["Mustermann, Max", "Schmidt, Erika", "Sauer 404", "8x57 IS", "12.12.2026", "Drückjagd"] {
            #expect(text.contains(expected), "Missing \(expected)")
        }
    }

    @Test func renderingWithSignaturesSucceeds() throws {
        var form = try makeForm()
        let context = try #require(CGContext(
            data: nil, width: 300, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 20, y: 40, width: 260, height: 8))
        form.lender.signaturePNG = SignatureImage.pngData(from: try #require(context.makeImage()))

        let withSignature = try LoanFormRenderer.render(form)
        form.includesSignatures = false
        let withoutSignature = try LoanFormRenderer.render(form)

        #expect(withSignature.count > withoutSignature.count)
    }

    @Test func missingTemplateThrows() throws {
        #expect(throws: LoanFormRenderer.RenderError.self) {
            try LoanFormRenderer.render(try makeForm(), templateURL: nil)
        }
    }

    @Test func suggestedFileNameIsSafe() throws {
        var form = try makeForm()
        form.borrower.lastName = "Müller/Lüdenscheidt"
        #expect(LoanFormRenderer.suggestedFileName(for: form) == "Leihschein_Mustermann_an_Müller-Lüdenscheidt_2026-12-12.pdf")
    }
}
