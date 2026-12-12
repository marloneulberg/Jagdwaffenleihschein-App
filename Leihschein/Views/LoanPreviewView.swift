import SwiftUI

/// Shows the rendered loan form with actions to print and save it.
struct LoanPreviewView: View {
    @Environment(\.dismiss) private var dismiss

    let rendered: RenderedLoanForm
    let onFinish: () -> Void

    @State private var isExporting = false
    @State private var exportMessage: String?

    var body: some View {
        content
            .fileExporter(
                isPresented: $isExporting,
                document: PDFFile(data: rendered.data),
                contentType: .pdf,
                defaultFilename: rendered.fileName
            ) { result in
                if case .failure(let error) = result {
                    exportMessage = error.localizedDescription
                }
            }
            .alert(
                "Sichern fehlgeschlagen",
                isPresented: Binding(get: { exportMessage != nil }, set: { if !$0 { exportMessage = nil } })
            ) {
                Button("OK") {}
            } message: {
                Text(exportMessage ?? "")
            }
    }

    #if os(macOS)
    /// macOS sheets only show cancellation/confirmation toolbar items, so the
    /// actions live in an explicit button bar below the preview.
    private var content: some View {
        VStack(spacing: 0) {
            PDFKitView(data: rendered.data)
            Divider()
            HStack(spacing: 12) {
                Button("Bearbeiten") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .help("Zurück zu den Angaben")
                Spacer()
                Button("Sichern …", systemImage: "square.and.arrow.down") { isExporting = true }
                    .keyboardShortcut("s")
                    .help("Leihschein als PDF sichern")
                Button("Drucken …", systemImage: "printer") { print() }
                    .keyboardShortcut("p")
                    .help("Leihschein drucken")
                Button("Fertig", action: onFinish)
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
            .padding(16)
        }
        .frame(minWidth: 640, idealWidth: 720, minHeight: 720, idealHeight: 920)
    }
    #else
    private var content: some View {
        NavigationStack {
            PDFKitView(data: rendered.data)
                .navigationTitle(rendered.fileName)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Bearbeiten") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Fertig", action: onFinish)
                    }
                    ToolbarItemGroup(placement: .bottomBar) {
                        Button("Sichern …", systemImage: "square.and.arrow.down") { isExporting = true }
                        Spacer()
                        Button("Drucken …", systemImage: "printer") { print() }
                    }
                }
        }
    }
    #endif

    private func print() {
        PDFPrinter.print(rendered.data, jobName: rendered.fileName)
    }
}
