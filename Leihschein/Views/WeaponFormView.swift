import SwiftUI

/// Sheet for creating or editing a weapon of a person.
struct WeaponFormView: View {
    @Environment(PersonStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var weapon: Weapon

    init(weapon: Weapon) {
        _weapon = State(initialValue: weapon)
    }

    private var ownerName: String {
        store.person(withID: weapon.ownerID)?.displayName ?? ""
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        TextField("Art", text: $weapon.kind)
                        Menu {
                            ForEach(Weapon.suggestedKinds, id: \.self) { kind in
                                Button(kind) { weapon.kind = kind }
                            }
                        } label: {
                            Image(systemName: "list.bullet")
                        }
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help("Vorschläge")
                    }
                    TextField("Hersteller/Modell", text: $weapon.manufacturerModel)
                    TextField("Kaliber", text: $weapon.caliber)
                    TextField("Nummer", text: $weapon.serialNumber)
                } header: {
                    Text("Waffe von \(ownerName)")
                }
            }
            .formStyle(.grouped)
            .navigationTitle(weapon.isPersisted ? "Waffe bearbeiten" : "Neue Waffe")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern") {
                        if store.save(weapon) != nil { dismiss() }
                    }
                    .disabled(!weapon.isValid)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 440, idealWidth: 480, minHeight: 300)
        #endif
    }
}
