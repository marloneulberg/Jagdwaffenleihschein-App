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

    @Test(.enabled(if: TemplateFixture.isAvailable))
    func templateFixtureIsAKnownVersionWithAllFields() throws {
        let data = try Data(contentsOf: try #require(TemplateFixture.url))
        #expect(try FormTemplate.check(data) == .known)
    }

    @Test func checkRejectsFilesThatAreNotPDFs() {
        #expect(throws: FormTemplate.TemplateError.self) {
            try FormTemplate.check(Data("kein PDF".utf8))
        }
    }

    @Test func checkRejectsPDFsWithoutTheFormFields() throws {
        let document = PDFDocument()
        document.insert(PDFPage(), at: 0)
        let data = try #require(document.dataRepresentation())
        #expect(throws: FormTemplate.TemplateError.self) {
            try FormTemplate.check(data)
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

    @Test(.enabled(if: TemplateFixture.isAvailable))
    func renderedPDFHasEditableFieldsWithTheValues() throws {
        let form = try makeForm()
        let data = try LoanFormRenderer.render(form, templateURL: TemplateFixture.url)
        let document = try #require(PDFDocument(data: data))
        let page = try #require(document.page(at: 0))

        #expect(document.pageCount == 1)
        let values = Dictionary(
            page.annotations.compactMap { annotation in annotation.fieldName.map { ($0, annotation.widgetStringValue ?? "") } },
            uniquingKeysWith: { first, _ in first }
        )
        #expect(values.count == LoanFormRenderer.Field.allCases.count)
        for (field, value) in LoanFormRenderer.fieldValues(for: form) {
            #expect(values[field.rawValue] == value, "Wrong value in \(field)")
        }
        #expect(values["Textfeld 20"] == "Für die Drückjagd am Wochenende.")

        // The fields form a proper AcroForm with a default appearance string for other viewers.
        let source = try #require(String(data: data, encoding: .isoLatin1))
        #expect(source.contains("/AcroForm"))
        #expect(source.contains("/DA (/Helv 8.000 Tf 0 g)"))
    }

    @Test(.enabled(if: TemplateFixture.isAvailable))
    func flattenedCopyForPrintingContainsTheValuesAsText() throws {
        let data = try LoanFormRenderer.render(try makeForm(), templateURL: TemplateFixture.url)
        let page = try #require(PDFDocument(data: PDFPrinter.flattened(data))?.page(at: 0))

        #expect(page.annotations.isEmpty)
        let text = try #require(page.string)
        for expected in ["Mustermann, Max", "Schmidt, Erika", "Sauer 404", "12.12.2026", "Drückjagd"] {
            #expect(text.contains(expected), "Missing \(expected)")
        }
    }

    @Test(.enabled(if: TemplateFixture.isAvailable))
    func renderingWithSignaturesSucceeds() throws {
        var form = try makeForm()
        let context = try #require(CGContext(
            data: nil, width: 300, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 20, y: 40, width: 260, height: 8))
        form.lender.signaturePNG = SignatureImage.pngData(from: try #require(context.makeImage()))

        let withSignature = try LoanFormRenderer.render(form, templateURL: TemplateFixture.url)
        form.includesSignatures = false
        let withoutSignature = try LoanFormRenderer.render(form, templateURL: TemplateFixture.url)

        #expect(withSignature.count > withoutSignature.count)
    }

    @Test(.enabled(if: TemplateFixture.isAvailable))
    func valuesShareTheirLabelsBaselineAndTheirBoxesLeftEdge() throws {
        let url = try #require(TemplateFixture.url)
        let page = try #require(PDFDocument(url: url)?.page(at: 0))
        let layouts = LoanFormRenderer.fieldLayouts(on: page)

        #expect(layouts.count == LoanFormRenderer.Field.allCases.count)

        // Rows of one box share a left edge.
        for fields in Dictionary(grouping: LoanFormRenderer.Field.allCases, by: \.box).values {
            let edges = Set(fields.compactMap { layouts[$0]?.rect.minX })
            #expect(edges.count == 1)
        }

        // Lender and borrower rows are printed on the same line.
        let lenderBaseline = try #require(layouts[.lenderName]?.baseline)
        let borrowerBaseline = try #require(layouts[.borrowerName]?.baseline)
        #expect(abs(lenderBaseline - borrowerBaseline) < 0.5)

        // "Art:" label sits at y 655.5–664.9, so the baseline must lie in its lower part.
        let kindBaseline = try #require(layouts[.weaponKind]?.baseline)
        #expect(kindBaseline > 655.5 && kindBaseline < 660)
    }

    @Test(.enabled(if: TemplateFixture.isAvailable))
    func overlongValuesStillRender() throws {
        var form = try makeForm()
        form.weapon.manufacturerModel = String(repeating: "Sehr langer Herstellername ", count: 10)
        form.remarks = String(repeating: "Viel Text für die Bemerkungen. ", count: 40)

        let url = try #require(TemplateFixture.url)
        let page = try #require(PDFDocument(url: url)?.page(at: 0))
        let layouts = LoanFormRenderer.fieldLayouts(on: page)
        let values = LoanFormRenderer.fieldValues(for: form)

        // Both values are shrunk and cut off instead of running over the form …
        let modelLayout = try #require(layouts[.weaponManufacturerModel])
        let model = LoanFormRenderer.textField(
            .weaponManufacturerModel, value: values[.weaponManufacturerModel]!, layout: modelLayout
        )
        #expect(model.fontSize == LoanFormRenderer.minimumFontSize)
        #expect(model.lines.count == 1)
        #expect(model.lines[0].text.hasSuffix("…"))
        #expect(LoanFormRenderer.width(of: model.lines[0].text, size: model.fontSize) <= model.rect.width)

        let remarksLayout = try #require(layouts[.remarks])
        let remarks = LoanFormRenderer.textField(.remarks, value: values[.remarks]!, layout: remarksLayout)
        #expect(remarks.lines.count == 4)
        #expect(remarks.lines.last?.text.hasSuffix("…") == true)
        #expect(remarks.lines.allSatisfy { $0.origin.y >= 0 && $0.origin.y + remarks.fontSize <= remarks.rect.height })

        // … while the fields keep the whole text.
        #expect(model.value == form.weapon.manufacturerModel.trimmingCharacters(in: .whitespaces))
        #expect(try LoanFormRenderer.render(form, templateURL: TemplateFixture.url).isEmpty == false)
    }

    @Test func fieldLiteralsAreEscapedAndWinAnsiEncoded() {
        #expect(FormFieldWriter.literal("a(b)\\c") == "(a\\(b\\)\\\\c)")
        #expect(FormFieldWriter.literal("Ä€") == "(\\304\\200)")
        #expect(FormFieldWriter.literal("ł") == "(?)")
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

    @Test func signatureBaselineSitsOnTheLineWithDescendersBelow() {
        let area = LoanFormRenderer.lenderSignatureArea
        // 400 x 100 px image whose writing line is 75 % down.
        let rect = LoanFormRenderer.signatureRect(
            imageSize: CGSize(width: 400, height: 100), baseline: 0.75, in: area
        )
        let scale = rect.height / 100
        let baselineY = rect.minY + 25 * scale

        #expect(abs(baselineY - area.baselineY) < 0.001)
        #expect(rect.maxY <= area.baselineY + area.heightAbove + 0.001)
        #expect(rect.minY >= area.baselineY - area.depthBelow - 0.001)
        #expect(rect.width <= area.width + 0.001)
    }

    @Test func signatureWithoutDescenderRestsOnTheLine() {
        let area = LoanFormRenderer.borrowerSignatureArea
        let rect = LoanFormRenderer.signatureRect(
            imageSize: CGSize(width: 1000, height: 200), baseline: 1, in: area
        )
        #expect(abs(rect.minY - area.baselineY) < 0.001)
        #expect(rect.minX == area.minX)
    }

    @Test func tallSignaturesAreLimitedInHeight() {
        let area = LoanFormRenderer.lenderSignatureArea
        // A short, tall signature that would otherwise fill all room above and below the line.
        let rect = LoanFormRenderer.signatureRect(
            imageSize: CGSize(width: 300, height: 150), baseline: 0.69, in: area
        )
        #expect(abs(rect.height - area.maximumHeight) < 0.001)
    }

    @Test func deepDescendersShrinkTheSignature() {
        let area = LoanFormRenderer.lenderSignatureArea
        // Half of the image is below the baseline: the room below the line limits the size.
        let rect = LoanFormRenderer.signatureRect(
            imageSize: CGSize(width: 400, height: 100), baseline: 0.5, in: area
        )
        #expect(abs(rect.height / 2 - area.depthBelow) < 0.001)
    }
}
