import SwiftUI
import UniformTypeIdentifiers

/// Sheet for creating or editing a person.
struct PersonFormView: View {
    @Environment(PersonStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var person: Person
    @State private var isImportingSignature = false
    @State private var signatureError: String?

    private let onSave: (Person) -> Void

    init(person: Person, onSave: @escaping (Person) -> Void = { _ in }) {
        _person = State(initialValue: person)
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Person") {
                    TextField("Nachname", text: $person.lastName)
                    TextField("Vorname", text: $person.firstName)
                }

                Section("Anschrift") {
                    TextField("Straße und Hausnummer", text: $person.street)
                    TextField("PLZ", text: $person.postalCode)
                    TextField("Ort", text: $person.city)
                }

                Section("Waffenbesitzkarte und Jagdschein") {
                    TextField("WBK-Nummer (optional)", text: $person.wbkNumber)
                    TextField("Jagdschein-Nummer", text: $person.huntingLicenseNumber)
                    DatePicker("ausgestellt am", selection: $person.licenseIssuedOn, displayedComponents: .date)
                    TextField("durch Behörde", text: $person.issuingAuthority)
                }

                signatureSection
            }
            .formStyle(.grouped)
            .navigationTitle(person.isPersisted ? "Person bearbeiten" : "Neue Person")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern") { save() }
                        .disabled(!person.isValid)
                }
            }
            .fileImporter(isPresented: $isImportingSignature, allowedContentTypes: [.image]) { result in
                switch result {
                case .success(let url):
                    loadSignature(from: url)
                case .failure(let error):
                    signatureError = error.localizedDescription
                }
            }
            .alert(
                "Bild konnte nicht geladen werden",
                isPresented: Binding(get: { signatureError != nil }, set: { if !$0 { signatureError = nil } })
            ) {
                Button("OK") {}
            } message: {
                Text(signatureError ?? "")
            }
        }
        #if os(macOS)
        .frame(minWidth: 480, idealWidth: 520, minHeight: 600, idealHeight: 680)
        #endif
    }

    private var signatureSection: some View {
        Section {
            SignatureView(
                pngData: person.signaturePNG,
                baseline: person.effectiveSignatureBaseline,
                maxHeight: 140,
                onBaselineChange: { person.signatureBaseline = $0 }
            )
                .frame(maxWidth: .infinity, alignment: .leading)
                .dropDestination(for: URL.self) { urls, _ in
                    guard let url = urls.first else { return false }
                    loadSignature(from: url)
                    return true
                }
            HStack {
                Button(person.signaturePNG == nil ? "Bild auswählen …" : "Anderes Bild …") {
                    isImportingSignature = true
                }
                if person.signaturePNG != nil {
                    Button("Linie automatisch setzen") {
                        person.signatureBaseline = person.signaturePNG
                            .flatMap(SignatureImage.cgImage(from:))
                            .map(SignatureImage.detectBaseline(in:))
                    }
                    Button("Entfernen", role: .destructive) {
                        person.signaturePNG = nil
                        person.signatureBaseline = nil
                    }
                }
            }
        } header: {
            Text("Unterschrift (optional)")
        } footer: {
            Text("Foto oder Scan der Unterschrift, am besten dunkle Schrift auf weißem Papier. Der helle Hintergrund wird automatisch entfernt.\n\nDie grüne Linie ist die Unterschriftslinie des Leihscheins. Sie wird automatisch gesetzt und lässt sich mit der Maus verschieben: Die Schrift soll auf der Linie stehen, Unterlängen wie bei g, j oder y dürfen darunter reichen.")
        }
    }

    private func loadSignature(from url: URL) {
        let didAccess = url.startAccessingSecurityScopedResource()
        defer { if didAccess { url.stopAccessingSecurityScopedResource() } }

        guard let data = try? Data(contentsOf: url),
              let png = SignatureImage.normalizedPNG(from: data) else {
            signatureError = "Die Datei ist kein unterstütztes Bild."
            return
        }
        person.signaturePNG = png
        person.signatureBaseline = SignatureImage.cgImage(from: png).map(SignatureImage.detectBaseline(in:))
    }

    private func save() {
        guard let saved = store.save(person) else { return }
        onSave(saved)
        dismiss()
    }
}
