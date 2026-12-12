import SwiftUI
import UniformTypeIdentifiers

/// Sets up the DJV form template: download it from the DJV website or pick a PDF.
struct TemplateSetupView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var isInstalled = FormTemplate.installedURL != nil
    @State private var result: FormTemplate.Check?
    @State private var errorMessage: String?
    @State private var isWorking = false
    @State private var isImporting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Formularvorlage", systemImage: "doc.text")
                .font(.title2.bold())

            Text("Leihschein füllt das „Musterformular zur Waffenausleihe“ des Deutschen Jagdverbands (DJV) aus. Das Formular gehört dem DJV und wird deshalb nicht mit der App ausgeliefert. Die App lädt es einmalig von der DJV-Website und speichert es auf diesem Gerät.")
                .fixedSize(horizontal: false, vertical: true)

            status

            HStack(spacing: 12) {
                Button(isInstalled ? "Neu herunterladen" : "Vom DJV herunterladen", systemImage: "arrow.down.circle") {
                    Task { await download() }
                }
                .buttonStyle(.borderedProminent)

                Button("PDF auswählen …", systemImage: "folder") {
                    isImporting = true
                }

                if isWorking {
                    ProgressView().controlSize(.small)
                }
            }
            .disabled(isWorking)

            Link("Downloadseite des DJV öffnen", destination: FormTemplate.downloadsPageURL)
                .font(.callout)

            Divider()

            HStack {
                Spacer()
                Button(isInstalled ? "Fertig" : "Später") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(24)
        #if os(macOS)
        .frame(width: 520)
        #endif
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.pdf]) { selection in
            switch selection {
            case .success(let url):
                apply { try FormTemplate.importFile(at: url) }
            case .failure(let error):
                errorMessage = error.localizedDescription
            }
        }
    }

    @ViewBuilder
    private var status: some View {
        if let errorMessage {
            Label(errorMessage, systemImage: "xmark.octagon.fill")
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        } else if result == .unknownVersion {
            Label("Vorlage gespeichert. Diese Version des Formulars kennt die App aber noch nicht. Alle Felder wurden gefunden, prüfe die Vorschau des ersten Leihscheins trotzdem genau, bevor du ihn verwendest.", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        } else if isInstalled {
            Label("Die Vorlage ist eingerichtet.", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        } else {
            Label("Noch keine Vorlage eingerichtet.", systemImage: "info.circle")
                .foregroundStyle(.secondary)
        }
    }

    private func download() async {
        isWorking = true
        defer { isWorking = false }
        do {
            let check = try await FormTemplate.download()
            succeed(with: check)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func apply(_ action: () throws -> FormTemplate.Check) {
        do {
            succeed(with: try action())
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func succeed(with check: FormTemplate.Check) {
        result = check
        errorMessage = nil
        isInstalled = true
    }
}

#Preview {
    TemplateSetupView()
}
