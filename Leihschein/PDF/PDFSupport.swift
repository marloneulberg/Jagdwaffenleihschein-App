import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// Read-only PDF preview backed by PDFKit. Form fields cannot be edited here, because
/// changes would not reach the saved or printed file.
private func readOnlyDocument(_ data: Data) -> PDFDocument? {
    let document = PDFDocument(data: data)
    for index in 0..<(document?.pageCount ?? 0) {
        for annotation in document?.page(at: index)?.annotations ?? [] where annotation.fieldName != nil {
            annotation.isReadOnly = true
        }
    }
    return document
}

/// Remembers which PDF a preview shows, so it is only reloaded when the PDF changes.
final class PDFPreviewCoordinator {
    var shownData: Data?
}

#if os(macOS)
struct PDFKitView: NSViewRepresentable {
    let data: Data

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displaysPageBreaks = true
        view.backgroundColor = .underPageBackgroundColor
        view.document = readOnlyDocument(data)
        context.coordinator.shownData = data
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        if context.coordinator.shownData != data {
            view.document = readOnlyDocument(data)
            context.coordinator.shownData = data
        }
    }

    func makeCoordinator() -> PDFPreviewCoordinator { PDFPreviewCoordinator() }
}
#else
struct PDFKitView: UIViewRepresentable {
    let data: Data

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.document = readOnlyDocument(data)
        context.coordinator.shownData = data
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        if context.coordinator.shownData != data {
            view.document = readOnlyDocument(data)
            context.coordinator.shownData = data
        }
    }

    func makeCoordinator() -> PDFPreviewCoordinator { PDFPreviewCoordinator() }
}
#endif

/// Opens the system print dialog for a PDF.
enum PDFPrinter {
    static func print(_ data: Data, jobName: String) {
        #if os(macOS)
        guard let document = PDFDocument(data: data) else { return }
        let printInfo = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
        printInfo.topMargin = 0
        printInfo.bottomMargin = 0
        printInfo.leftMargin = 0
        printInfo.rightMargin = 0
        printInfo.orientation = .portrait

        guard let operation = document.printOperation(
            for: printInfo, scalingMode: .pageScaleToFit, autoRotate: true
        ) else { return }
        operation.jobTitle = jobName
        operation.showsPrintPanel = true
        operation.showsProgressPanel = true
        // Runs app-modally; `document` stays alive until printing has been handed off.
        operation.run()
        #else
        let printInfo = UIPrintInfo(dictionary: nil)
        printInfo.jobName = jobName
        printInfo.outputType = .general
        let controller = UIPrintInteractionController.shared
        controller.printInfo = printInfo
        controller.printingItem = flattened(data)
        controller.present(animated: true)
        #endif
    }

    /// A copy with the form fields drawn into the pages. iOS prints PDFs with Core
    /// Graphics, which leaves out form fields and with them the filled-in values.
    static func flattened(_ data: Data) -> Data {
        guard let document = PDFDocument(data: data), document.pageCount > 0 else { return data }
        let output = NSMutableData()
        guard let consumer = CGDataConsumer(data: output as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: nil, nil)
        else { return data }

        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            var mediaBox = page.bounds(for: .mediaBox)
            let pageInfo = [kCGPDFContextMediaBox: Data(bytes: &mediaBox, count: MemoryLayout<CGRect>.size)]
            context.beginPDFPage(pageInfo as CFDictionary)
            page.draw(with: .mediaBox, to: context)
            context.endPDFPage()
        }
        context.closePDF()
        return output as Data
    }
}

/// Wraps PDF data so it can be written with `fileExporter`.
nonisolated struct PDFFile: FileDocument {
    static var readableContentTypes: [UTType] { [.pdf] }

    let data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
