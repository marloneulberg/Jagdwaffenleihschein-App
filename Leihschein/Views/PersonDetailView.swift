import SwiftUI

/// Shows a person's data and manages their weapons.
struct PersonDetailView: View {
    @Environment(PersonStore.self) private var store

    let personID: Int64
    let onDelete: (Person) -> Void

    @State private var editedPerson: EditorItem<Person>?
    @State private var editedWeapon: EditorItem<Weapon>?
    @State private var weaponPendingDeletion: Weapon?

    var body: some View {
        if let person = store.person(withID: personID) {
            content(for: person)
        } else {
            ContentUnavailableView("Person nicht gefunden", systemImage: "person.crop.circle.badge.questionmark")
        }
    }

    private func content(for person: Person) -> some View {
        let weapons = store.weapons(ownedBy: person.id)

        return Form {
            Section("Person") {
                LabeledContent("Name, Vorname", value: person.formalName)
                LabeledContent("Anschrift", value: person.street)
                LabeledContent("PLZ, Ort", value: person.postalCodeAndCity)
            }

            Section("Waffenbesitzkarte und Jagdschein") {
                LabeledContent("WBK-Nummer", value: person.wbkNumber.isEmpty ? "–" : person.wbkNumber)
                LabeledContent("Jagdschein-Nummer", value: person.huntingLicenseNumber)
                LabeledContent("ausgestellt am", value: GermanDate.string(from: person.licenseIssuedOn))
                LabeledContent("durch Behörde", value: person.issuingAuthority)
            }

            Section("Unterschrift") {
                SignatureView(pngData: person.signaturePNG, baseline: person.effectiveSignatureBaseline)
            }

            Section {
                if weapons.isEmpty {
                    Text("Noch keine Waffen erfasst.")
                        .foregroundStyle(.secondary)
                }
                ForEach(weapons) { weapon in
                    WeaponRow(
                        weapon: weapon,
                        onEdit: { editedWeapon = EditorItem(value: weapon) },
                        onDelete: { weaponPendingDeletion = weapon }
                    )
                }
                Button("Waffe hinzufügen", systemImage: "plus") {
                    editedWeapon = EditorItem(value: Weapon(ownerID: person.id))
                }
            } header: {
                Text("Waffen (\(weapons.count))")
            }
        }
        .formStyle(.grouped)
        .navigationTitle(person.displayName)
        .toolbar {
            ToolbarItemGroup {
                Button("Bearbeiten", systemImage: "pencil") {
                    editedPerson = EditorItem(value: person)
                }
                .help("Person bearbeiten")
                Button("Löschen", systemImage: "trash", role: .destructive) {
                    onDelete(person)
                }
                .help("Person löschen")
            }
        }
        .sheet(item: $editedPerson) { item in
            PersonFormView(person: item.value)
        }
        .sheet(item: $editedWeapon) { item in
            WeaponFormView(weapon: item.value)
        }
        .confirmationDialog(
            "Waffe löschen?",
            isPresented: Binding(
                get: { weaponPendingDeletion != nil },
                set: { if !$0 { weaponPendingDeletion = nil } }
            ),
            presenting: weaponPendingDeletion
        ) { weapon in
            Button("Löschen", role: .destructive) {
                store.deleteWeapon(id: weapon.id)
            }
        } message: { weapon in
            Text("„\(weapon.kind) – \(weapon.manufacturerModel)“ wird dauerhaft gelöscht.")
        }
    }
}

/// One weapon in the person's weapon list.
private struct WeaponRow: View {
    let weapon: Weapon
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(weapon.kind) – \(weapon.manufacturerModel)")
                    .fontWeight(.medium)
                Text("Kaliber: \(weapon.caliber) · Nummer: \(weapon.serialNumber)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Bearbeiten", systemImage: "pencil", action: onEdit)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Waffe bearbeiten")
            Button("Löschen", systemImage: "trash", role: .destructive, action: onDelete)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Waffe löschen")
        }
        .contentShape(Rectangle())
        .contextMenu {
            Button("Bearbeiten", systemImage: "pencil", action: onEdit)
            Button("Löschen", systemImage: "trash", role: .destructive, action: onDelete)
        }
    }
}
