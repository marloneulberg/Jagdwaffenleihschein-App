import CoreGraphics
import CoreText
import Foundation
import PDFKit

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

        /// Fields in the same box of the form. Their values share one left edge,
        /// because the template's own fields start at slightly different positions.
        var box: Int {
            switch self {
            case .weaponKind, .weaponManufacturerModel, .weaponCaliber, .weaponSerialNumber: 0
            case .lenderName, .lenderStreet, .lenderPostalCodeCity: 1
            case .borrowerName, .borrowerStreet, .borrowerPostalCodeCity: 2
            case .lenderWBKNumber, .lenderHuntingLicenseNumber, .lenderLicenseIssuedOn, .lenderIssuingAuthority: 3
            case .borrowerWBKNumber, .borrowerHuntingLicenseNumber, .borrowerLicenseIssuedOn, .borrowerIssuingAuthority: 4
            case .handoverDate, .remarks: 5
            }
        }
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

    /// Where a signature goes, in PDF points (origin bottom left).
    struct SignatureArea {
        /// Left edge and usable width.
        var minX: CGFloat
        var width: CGFloat
        /// The signature's baseline is placed here, just on the printed line (y ≈ 148).
        var baselineY: CGFloat = 149
        /// Room above the baseline, leaving a small gap below the box heading (y ≈ 197).
        var heightAbove: CGFloat = 45.5
        /// Room below the baseline for descenders. They may run slightly past the grey
        /// box's edge (y ≈ 133), as on a paper form.
        var depthBelow: CGFloat = 20
        /// Overall height limit, so short signatures with tall letters do not get oversized.
        var maximumHeight: CGFloat = 55
    }

    /// Both areas span nearly the full length of the printed signature lines.
    static let lenderSignatureArea = SignatureArea(minX: 61, width: 223)
    static let borrowerSignatureArea = SignatureArea(minX: 313, width: 223)

    /// Matches the template's own labels (7.7 pt), so values and labels look alike.
    static let fontSize: CGFloat = 8
    /// Long values are shrunk down to this size before they are cut off.
    static let minimumFontSize: CGFloat = 6
    private static let fontName = "Helvetica"
    /// Horizontal inset of the text inside a field.
    private static let textInset: CGFloat = 2
    /// Most lines the remarks area can hold above its label line.
    private static let maximumRemarksLines = 4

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
        let layouts = fieldLayouts(on: page)
        // The values are drawn as plain text, so the interactive fields are not needed.
        for annotation in page.annotations where annotation.fieldName != nil {
            page.removeAnnotation(annotation)
        }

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
        page.draw(with: .mediaBox, to: context)

        for (field, value) in fieldValues(for: form) where !value.isEmpty {
            guard let layout = layouts[field] else { continue }
            if field == .remarks {
                drawWrapped(value, in: layout, context: context)
            } else {
                drawSingleLine(value, in: layout, context: context)
            }
        }

        if form.includesSignatures {
            draw(signatureOf: form.lender, in: lenderSignatureArea, context: context)
            draw(signatureOf: form.borrower, in: borrowerSignatureArea, context: context)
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

    /// Where a field's value goes: the field's area and the baseline of its printed label.
    struct FieldLayout {
        var rect: CGRect
        var baseline: CGFloat
    }

    /// Finds each form field and the baseline of the label printed next to it, so that
    /// values sit on the same line as "Art:", "Name, Vorname:" etc.
    static func fieldLayouts(on page: PDFPage) -> [Field: FieldLayout] {
        let labels = (page.selection(for: page.bounds(for: .mediaBox))?.selectionsByLine() ?? [])
            .map { $0.bounds(for: page) }
            .filter { !$0.isEmpty }

        var layouts: [Field: FieldLayout] = [:]
        for annotation in page.annotations {
            guard let name = annotation.fieldName, let field = Field(rawValue: name) else { continue }
            let rect = annotation.bounds
            // The label is left of the field, in the same column and vertically closest.
            let label = labels
                .filter { $0.maxX <= rect.minX + 1 && rect.minX - $0.minX < 260 && abs($0.midY - rect.midY) < 20 }
                .min { abs($0.midY - rect.midY) < abs($1.midY - rect.midY) }
            let baseline = label.map { $0.minY + labelDescent(forLineHeight: $0.height) } ?? rect.minY + 3
            layouts[field] = FieldLayout(rect: rect, baseline: baseline)
        }

        // Align each box's values on the rightmost field start in that box.
        let leftEdges = Dictionary(grouping: layouts, by: { $0.key.box })
            .mapValues { entries in entries.map(\.value.rect.minX).max() ?? 0 }
        for (field, layout) in layouts {
            guard let leftEdge = leftEdges[field.box] else { continue }
            var rect = layout.rect
            rect.size.width = rect.maxX - leftEdge
            rect.origin.x = leftEdge
            layouts[field]?.rect = rect
        }
        return layouts
    }

    /// Distance from the bottom of a text selection to its baseline.
    private static func labelDescent(forLineHeight height: CGFloat) -> CGFloat {
        height * 0.21
    }

    private static func line(_ text: String, size: CGFloat) -> CTLine {
        let attributes: [CFString: Any] = [
            kCTFontAttributeName: CTFontCreateWithName(fontName as CFString, size, nil),
            kCTForegroundColorAttributeName: CGColor(gray: 0, alpha: 1),
        ]
        let string = CFAttributedStringCreate(nil, text as CFString, attributes as CFDictionary)!
        return CTLineCreateWithAttributedString(string)
    }

    private static func width(of line: CTLine) -> CGFloat {
        CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }

    private static func drawSingleLine(_ text: String, in layout: FieldLayout, context: CGContext) {
        let available = layout.rect.width - 2 * textInset
        var size = fontSize
        var textLine = line(text, size: size)
        while width(of: textLine) > available, size > minimumFontSize {
            size -= 0.5
            textLine = line(text, size: size)
        }
        if width(of: textLine) > available {
            let ellipsis = line("…", size: size)
            textLine = CTLineCreateTruncatedLine(textLine, Double(available), .end, ellipsis) ?? textLine
        }
        draw(textLine, at: CGPoint(x: layout.rect.minX + textInset, y: layout.baseline), context: context)
    }

    /// Wraps the remarks; the last line sits on the label baseline and earlier lines stack above it.
    /// Text that does not fit even at the minimum size is cut off with "…".
    private static func drawWrapped(_ text: String, in layout: FieldLayout, context: CGContext) {
        let available = layout.rect.width - 2 * textInset
        var size = fontSize
        var lines = wrappedLines(text, size: size, width: available)
        while lines.count > maximumRemarksLines, size > minimumFontSize {
            size -= 0.5
            lines = wrappedLines(text, size: size, width: available)
        }

        var visible = lines.prefix(maximumRemarksLines).map(\.line)
        if lines.count > maximumRemarksLines {
            // Re-flow everything from the last visible line onwards into one truncated line.
            let remainder = line(lines[maximumRemarksLines - 1].remainder, size: size)
            let ellipsis = line("…", size: size)
            if let truncated = CTLineCreateTruncatedLine(remainder, Double(available), .end, ellipsis) {
                visible[maximumRemarksLines - 1] = truncated
            }
        }

        let leading = size * 1.25
        for (index, textLine) in visible.enumerated() {
            let y = layout.baseline + CGFloat(visible.count - 1 - index) * leading
            draw(textLine, at: CGPoint(x: layout.rect.minX + textInset, y: y), context: context)
        }
    }

    /// Breaks text into lines. `remainder` is the text from the line's start to the very end,
    /// with paragraph breaks replaced by spaces.
    private static func wrappedLines(_ text: String, size: CGFloat, width: CGFloat) -> [(line: CTLine, remainder: String)] {
        let paragraphs = text.components(separatedBy: .newlines)
        var result: [(line: CTLine, remainder: String)] = []

        for (paragraphIndex, paragraph) in paragraphs.enumerated() {
            let following = paragraphs[(paragraphIndex + 1)...].joined(separator: " ")
            let attributes: [CFString: Any] = [
                kCTFontAttributeName: CTFontCreateWithName(fontName as CFString, size, nil),
                kCTForegroundColorAttributeName: CGColor(gray: 0, alpha: 1),
            ]
            let string = CFAttributedStringCreate(nil, paragraph as CFString, attributes as CFDictionary)!
            let typesetter = CTTypesetterCreateWithAttributedString(string)
            let length = CFAttributedStringGetLength(string)
            let utf16 = paragraph as NSString

            if length == 0 {
                result.append((line("", size: size), following))
            }
            var start = 0
            while start < length {
                let count = CTTypesetterSuggestLineBreak(typesetter, start, Double(width))
                guard count > 0 else { break }
                let rest = utf16.substring(from: start)
                let remainder = following.isEmpty ? rest : rest + " " + following
                result.append((CTTypesetterCreateLine(typesetter, CFRange(location: start, length: count)), remainder))
                start += count
            }
        }
        return result
    }

    private static func draw(_ textLine: CTLine, at point: CGPoint, context: CGContext) {
        context.saveGState()
        context.textMatrix = .identity
        context.textPosition = point
        CTLineDraw(textLine, context)
        context.restoreGState()
    }

    /// The rectangle a signature image is drawn into: the image's baseline sits on the
    /// signature line, the writing above it and descenders below it. The image is scaled
    /// down as needed so neither part leaves its area.
    static func signatureRect(imageSize: CGSize, baseline: Double, in area: SignatureArea) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return .zero }
        let baseline = CGFloat(min(1, max(0, baseline)))
        let partAbove = imageSize.height * baseline
        let partBelow = imageSize.height * (1 - baseline)

        var scale = area.width / imageSize.width
        if partAbove > 0 { scale = min(scale, area.heightAbove / partAbove) }
        if partBelow > 0 { scale = min(scale, area.depthBelow / partBelow) }
        scale = min(scale, area.maximumHeight / imageSize.height)

        let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(x: area.minX, y: area.baselineY - partBelow * scale, width: size.width, height: size.height)
    }

    private static func draw(signatureOf person: Person, in area: SignatureArea, context: CGContext) {
        guard let pngData = person.signaturePNG, let image = SignatureImage.cgImage(from: pngData),
              image.width > 0, image.height > 0 else { return }

        let baseline = person.signatureBaseline ?? SignatureImage.detectBaseline(in: image)
        let target = signatureRect(
            imageSize: CGSize(width: image.width, height: image.height),
            baseline: baseline,
            in: area
        )

        context.saveGState()
        context.interpolationQuality = .high
        context.draw(image, in: target)
        context.restoreGState()
    }
}
