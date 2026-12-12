import CoreGraphics
import Foundation

/// Adds fillable text fields (an AcroForm) to a single-page PDF written by Core Graphics.
///
/// PDFKit can add form fields too, but it writes their default appearance (`/DA`) as a
/// name instead of a string and sometimes leaves out the `/AcroForm` entry, so other
/// PDF viewers such as Adobe Acrobat do not treat them as a form. The fields are
/// therefore written by hand, as an incremental update appended to the original file.
nonisolated enum FormFieldWriter {
    /// One line of text in a field's appearance, in coordinates relative to the field's
    /// lower-left corner.
    struct TextLine: Equatable, Sendable {
        var text: String
        var origin: CGPoint
    }

    /// A text field with its value and how the value is shown until someone edits it.
    struct TextField: Sendable {
        var name: String
        var value: String
        /// Field rectangle in page coordinates.
        var rect: CGRect
        var fontSize: CGFloat
        var isMultiline: Bool = false
        var lines: [TextLine]
    }

    enum WriteError: LocalizedError {
        case unexpectedStructure

        var errorDescription: String? {
            "Die Formularfelder konnten nicht in das PDF geschrieben werden."
        }
    }

    /// Name of the font resource; Helvetica is one of the standard PDF fonts every viewer has.
    static let fontResourceName = "Helv"

    /// Appends `fields` to the first page of `pdf`. The page must not have annotations yet.
    static func addingFields(_ fields: [TextField], to pdf: Data) throws -> Data {
        guard let source = String(data: pdf, encoding: .isoLatin1) else { throw WriteError.unexpectedStructure }

        // Trailer of the last section: root object, object count, start of the cross-reference table.
        guard let trailerStart = source.range(of: "trailer", options: .backwards),
              let trailerDict = dictionary(in: source, from: trailerStart.upperBound),
              let rootNumber = reference(named: "Root", in: trailerDict),
              let size = integer(named: "Size", in: trailerDict),
              let startXRefRange = source.range(of: "startxref", options: .backwards),
              let previousXRef = Int(source[startXRefRange.upperBound...]
                  .trimmingCharacters(in: .whitespacesAndNewlines)
                  .prefix { $0.isNumber })
        else { throw WriteError.unexpectedStructure }

        let offsets = try objectOffsets(in: source, xrefOffset: previousXRef)
        func body(_ number: Int) -> String? {
            // Decoded as Latin-1, every byte is one Unicode scalar.
            guard let offset = offsets[number], offset < source.unicodeScalars.count else { return nil }
            return dictionary(in: source, from: source.unicodeScalars.index(source.startIndex, offsetBy: offset))
        }

        guard let catalog = body(rootNumber),
              let pagesNumber = reference(named: "Pages", in: catalog),
              let pages = body(pagesNumber),
              let pageNumber = firstKid(in: pages),
              let page = body(pageNumber),
              !page.contains("/Annots"), !catalog.contains("/AcroForm")
        else { throw WriteError.unexpectedStructure }

        // Object numbers of the new objects.
        var nextNumber = size
        func allocate() -> Int {
            defer { nextNumber += 1 }
            return nextNumber
        }
        let fontNumber = allocate()
        let acroFormNumber = allocate()
        let fieldNumbers = fields.map { _ in (widget: allocate(), appearance: allocate()) }

        var objects: [(number: Int, body: Data)] = []
        func add(_ number: Int, _ body: String) { objects.append((number, latin1(body))) }

        add(fontNumber, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>")

        let fieldReferences = fieldNumbers.map { "\($0.widget) 0 R" }.joined(separator: " ")
        add(acroFormNumber, """
            << /Fields [ \(fieldReferences) ] /DR << /Font << /\(fontResourceName) \(fontNumber) 0 R >> >> \
            /DA (/\(fontResourceName) 0 Tf 0 g) >>
            """)

        for (field, numbers) in zip(fields, fieldNumbers) {
            let size = number(field.fontSize)
            let flags = field.isMultiline ? " /Ff 4096" : ""
            add(numbers.widget, """
                << /Type /Annot /Subtype /Widget /FT /Tx /F 4 /T \(literal(field.name)) \
                /V \(textString(field.value)) /DA (/\(fontResourceName) \(size) Tf 0 g)\(flags) \
                /Rect [ \(number(field.rect.minX)) \(number(field.rect.minY)) \(number(field.rect.maxX)) \(number(field.rect.maxY)) ] \
                /P \(pageNumber) 0 R /MK << >> /AP << /N \(numbers.appearance) 0 R >> >>
                """)

            var stream = "/Tx BMC\nq BT\n/\(fontResourceName) \(size) Tf 0 g\n"
            for line in field.lines {
                stream += "1 0 0 1 \(number(line.origin.x)) \(number(line.origin.y)) Tm \(literal(line.text)) Tj\n"
            }
            stream += "ET Q\nEMC\n"
            let content = latin1(stream)
            var body = latin1("""
                << /Type /XObject /Subtype /Form /BBox [ 0 0 \(number(field.rect.width)) \(number(field.rect.height)) ] \
                /Resources << /Font << /\(fontResourceName) \(fontNumber) 0 R >> >> /Length \(content.count) >>
                stream\n
                """)
            body.append(content)
            body.append(latin1("endstream"))
            objects.append((numbers.appearance, body))
        }

        // Catalog and page again, now pointing at the form and its fields.
        let widgetReferences = fieldNumbers.map { "\($0.widget) 0 R" }.joined(separator: " ")
        add(rootNumber, try appending("/AcroForm \(acroFormNumber) 0 R", to: catalog))
        add(pageNumber, try appending("/Annots [ \(widgetReferences) ]", to: page))

        // Write the update: objects, cross-reference table, trailer.
        var output = pdf
        if output.last != UInt8(ascii: "\n") { output.append(UInt8(ascii: "\n")) }
        var newOffsets: [(number: Int, offset: Int)] = []
        for object in objects {
            newOffsets.append((object.number, output.count))
            output.append(latin1("\(object.number) 0 obj\n"))
            output.append(object.body)
            output.append(latin1("\nendobj\n"))
        }

        let xrefOffset = output.count
        var xref = "xref\n"
        for entry in newOffsets.sorted(by: { $0.number < $1.number }) {
            xref += "\(entry.number) 1\n" + String(format: "%010d 00000 n \n", entry.offset)
        }
        output.append(latin1(xref))

        var trailer = trailerDict.replacingOccurrences(
            of: #"/Size\s+\d+"#, with: "/Size \(nextNumber)", options: .regularExpression
        )
        trailer = try appending("/Prev \(previousXRef)", to: trailer)
        output.append(latin1("trailer\n\(trailer)\nstartxref\n\(xrefOffset)\n%%EOF\n"))
        return output
    }

    // MARK: - Reading the original file

    /// The dictionary starting at the first "<<" after `index`, including its delimiters.
    private static func dictionary(in source: String, from index: String.Index) -> String? {
        guard let start = source.range(of: "<<", range: index..<source.endIndex)?.lowerBound else { return nil }
        var depth = 0
        var position = start
        while position < source.endIndex {
            let rest = source[position...]
            if rest.hasPrefix("<<") {
                depth += 1
                position = source.index(position, offsetBy: 2)
            } else if rest.hasPrefix(">>") {
                depth -= 1
                position = source.index(position, offsetBy: 2)
                if depth == 0 { return String(source[start..<position]) }
            } else {
                position = source.index(after: position)
            }
        }
        return nil
    }

    /// Byte offsets of the objects listed in a classic cross-reference table, as Core Graphics
    /// writes it. Only the first section is read: the file has no earlier updates.
    private static func objectOffsets(in source: String, xrefOffset: Int) throws -> [Int: Int] {
        let scalars = source.unicodeScalars
        guard xrefOffset < scalars.count else { throw WriteError.unexpectedStructure }
        let table = String(scalars[scalars.index(scalars.startIndex, offsetBy: xrefOffset)...])
        guard table.hasPrefix("xref"), let end = table.range(of: "trailer") else { throw WriteError.unexpectedStructure }

        var offsets: [Int: Int] = [:]
        let lines = table[..<end.lowerBound]
            .split(whereSeparator: \.isNewline)
            .dropFirst()
            .map { $0.split(separator: " ") }
        var number = 0
        for fields in lines {
            if fields.count == 2, let first = Int(fields[0]) {
                number = first
            } else if fields.count == 3, let offset = Int(fields[0]) {
                if fields[2] == "n" { offsets[number] = offset }
                number += 1
            } else {
                throw WriteError.unexpectedStructure
            }
        }
        return offsets
    }

    private static func reference(named key: String, in dictionary: String) -> Int? {
        firstMatch(#"/\#(key)\s+(\d+)\s+0\s+R"#, in: dictionary)
    }

    private static func integer(named key: String, in dictionary: String) -> Int? {
        firstMatch(#"/\#(key)\s+(\d+)"#, in: dictionary)
    }

    private static func firstKid(in pages: String) -> Int? {
        firstMatch(#"/Kids\s*\[\s*(\d+)\s+0\s+R"#, in: pages)
    }

    private static func firstMatch(_ pattern: String, in text: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text)
        else { return nil }
        return Int(text[range])
    }

    /// Adds an entry to a dictionary written as "<< ... >>".
    private static func appending(_ entry: String, to dictionary: String) throws -> String {
        guard let end = dictionary.range(of: ">>", options: .backwards) else { throw WriteError.unexpectedStructure }
        return dictionary[..<end.lowerBound] + " " + entry + " >>"
    }

    // MARK: - Writing PDF values

    private static func latin1(_ string: String) -> Data {
        Data(string.unicodeScalars.map { $0.value < 256 ? UInt8($0.value) : UInt8(ascii: "?") })
    }

    private static func number(_ value: CGFloat) -> String {
        String(format: "%.3f", Double(value))
    }

    /// A literal string in WinAnsi encoding, the encoding of the field font.
    /// Characters the font cannot show become "?".
    static func literal(_ text: String) -> String {
        var result = "("
        for character in text {
            let bytes = String(character).data(using: .windowsCP1252) ?? Data([UInt8(ascii: "?")])
            for byte in bytes {
                switch byte {
                case UInt8(ascii: "("), UInt8(ascii: ")"), UInt8(ascii: "\\"):
                    result += "\\" + String(UnicodeScalar(byte))
                case 32..<127:
                    result += String(UnicodeScalar(byte))
                default:
                    result += String(format: "\\%03o", byte)
                }
            }
        }
        return result + ")"
    }

    /// A text string in UTF-16 with byte order mark, so field values keep every character.
    private static func textString(_ text: String) -> String {
        "<FEFF" + text.utf16.map { String(format: "%04X", $0) }.joined() + ">"
    }
}
