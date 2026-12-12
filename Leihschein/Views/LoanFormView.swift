import SwiftUI

/// Collects lender, weapon, borrower, date and remarks, then renders the loan form.
struct LoanFormView: View {
    @Environment(PersonStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var lenderID: Int64?
    @State private var weaponID: Int64?
    @State private var borrowerID: Int64?
    @State private var handoverDate = Date.now
    @State private var remarks = ""
    @State private var includesSignatures = true

    @State private var renderedForm: RenderedLoanForm?
    @State private var errorMessage: String?

    init(preselectedLenderID: Int64? = nil) {
        _lenderID = State(initialValue: preselectedLenderID)
    }

    private var lender: Person? { store.person(withID: lenderID) }
    private var borrower: Person? { store.person(withID: borrowerID) }
    private var weapon: Weapon? { store.weapon(withID: weaponID) }
    private var lenderWeapons: [Weapon] { store.weapons(ownedBy: lenderID) }
    private var borrowerCandidates: [Person] { store.persons.filter { $0.id != lenderID } }

    /// The complete form, or nil while required selections are missing.
    private var loanForm: LoanForm? {
        guard let lender, let borrower, let weapon, weapon.ownerID == lender.id, lender.id != borrower.id else {
            return nil
        }
        return LoanForm(
            weapon: weapon,
            lender: lender,
            borrower: borrower,
            handoverDate: handoverDate,
            remarks: remarks,
            includesSignatures: includesSignatures
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Leihgeber (Überlasser)") {
                    Picker("Leihgeber", selection: $lenderID) {
                        Text("Bitte wählen").tag(Int64?.none)
                        ForEach(store.persons) { person in
                            Text(person.formalName).tag(Int64?.some(person.id))
                        }
                    }
                }

                Section("Waffe") {
                    if lender == nil {
                        Text("Wähle zuerst einen Leihgeber.")
                            .foregroundStyle(.secondary)
                    } else if lenderWeapons.isEmpty {
                        Text("Für diese Person sind keine Waffen hinterlegt.")
                            .foregroundStyle(.secondary)
                    } else {
                        Picker("Waffe", selection: $weaponID) {
                            Text("Bitte wählen").tag(Int64?.none)
                            ForEach(lenderWeapons) { weapon in
                                Text(weapon.summary).tag(Int64?.some(weapon.id))
                            }
                        }
                    }
                }

                Section("Leihnehmer") {
                    Picker("Leihnehmer", selection: $borrowerID) {
                        Text("Bitte wählen").tag(Int64?.none)
                        ForEach(borrowerCandidates) { person in
                            Text(person.formalName).tag(Int64?.some(person.id))
                        }
                    }
                }

                Section {
                    DatePicker("Datum der Übergabe", selection: $handoverDate, displayedComponents: .date)
                    TextField("Bemerkungen (optional)", text: $remarks, axis: .vertical)
                        .lineLimit(2...4)
                } header: {
                    Text("Übergabe")
                } footer: {
                    Text("Auf dem Formular ist Platz für etwa vier Zeilen. Längerer Text wird verkleinert und notfalls gekürzt.")
                }

                Section {
                    Toggle("Hinterlegte Unterschriften einfügen", isOn: $includesSignatures)
                } footer: {
                    if let hint = missingSignatureHint {
                        Text(hint)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Leihschein erstellen")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("PDF erstellen") { render() }
                        .disabled(loanForm == nil)
                }
            }
            .onAppear(perform: selectSingleWeaponIfPossible)
            .onChange(of: lenderID) {
                if borrowerID == lenderID { borrowerID = nil }
                if weapon?.ownerID != lenderID { weaponID = nil }
                selectSingleWeaponIfPossible()
            }
            .sheet(item: $renderedForm) { rendered in
                LoanPreviewView(rendered: rendered) {
                    // "Fertig" in the preview closes the whole flow.
                    renderedForm = nil
                    dismiss()
                }
            }
            .alert(
                "Leihschein konnte nicht erstellt werden",
                isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
            ) {
                Button("OK") {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
        #if os(macOS)
        .frame(minWidth: 520, idealWidth: 560, minHeight: 560, idealHeight: 620)
        #endif
    }

    private var missingSignatureHint: String? {
        guard includesSignatures else { return nil }
        let missing = [lender, borrower]
            .compactMap { $0 }
            .filter { $0.signaturePNG == nil }
            .map(\.displayName)
        guard !missing.isEmpty else { return nil }
        return "Ohne hinterlegte Unterschrift: \(missing.joined(separator: ", ")). Dieses Feld bleibt zum Unterschreiben frei."
    }

    private func selectSingleWeaponIfPossible() {
        if weaponID == nil, lenderWeapons.count == 1 {
            weaponID = lenderWeapons[0].id
        }
    }

    private func render() {
        guard let loanForm else { return }
        do {
            let data = try LoanFormRenderer.render(loanForm)
            renderedForm = RenderedLoanForm(
                data: data,
                fileName: LoanFormRenderer.suggestedFileName(for: loanForm)
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// A rendered PDF ready for preview, printing and saving.
struct RenderedLoanForm: Identifiable {
    let id = UUID()
    let data: Data
    let fileName: String
}
