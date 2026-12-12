import SwiftUI

/// Main window: person list in the sidebar, person details on the right.
struct ContentView: View {
    @Environment(PersonStore.self) private var store

    @State private var selectedPersonID: Int64?
    @State private var newPerson: EditorItem<Person>?
    @State private var personPendingDeletion: Person?
    @State private var loanFormRequest: EditorItem<Int64?>?
    @State private var searchText = ""

    private var filteredPersons: [Person] {
        let query = searchText.trimmed
        guard !query.isEmpty else { return store.persons }
        return store.persons.filter {
            $0.displayName.localizedStandardContains(query) || $0.city.localizedStandardContains(query)
        }
    }

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            NavigationStack {
                Group {
                    if let selectedPersonID, store.person(withID: selectedPersonID) != nil {
                        PersonDetailView(personID: selectedPersonID) { person in
                            personPendingDeletion = person
                        }
                        .id(selectedPersonID)
                    } else {
                        ContentUnavailableView(
                            "Keine Person ausgewählt",
                            systemImage: "person.crop.rectangle",
                            description: Text("Wähle links eine Person aus oder lege eine neue an.")
                        )
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Leihschein erstellen", systemImage: "doc.badge.plus") {
                            // The selected person is suggested as lender.
                            loanFormRequest = EditorItem(value: selectedPersonID)
                        }
                        .labelStyle(.titleAndIcon)
                        .keyboardShortcut("l")
                        .disabled(store.persons.count < 2)
                        .help(store.persons.count < 2
                              ? "Für einen Leihschein werden mindestens zwei Personen benötigt."
                              : "Leihschein erstellen")
                    }
                }
            }
        }
        .sheet(item: $loanFormRequest) { item in
            LoanFormView(preselectedLenderID: item.value)
        }
        .sheet(item: $newPerson) { item in
            PersonFormView(person: item.value) { saved in
                selectedPersonID = saved.id
            }
        }
        .confirmationDialog(
            "Person löschen?",
            isPresented: Binding(
                get: { personPendingDeletion != nil },
                set: { if !$0 { personPendingDeletion = nil } }
            ),
            presenting: personPendingDeletion
        ) { person in
            Button("Löschen", role: .destructive) {
                if selectedPersonID == person.id { selectedPersonID = nil }
                store.deletePerson(id: person.id)
            }
        } message: { person in
            Text("„\(person.displayName)“ und alle zugehörigen Waffen werden dauerhaft gelöscht.")
        }
        .alert(
            "Fehler",
            isPresented: Binding(
                get: { store.errorMessage != nil },
                set: { if !$0 { store.errorMessage = nil } }
            )
        ) {
            Button("OK") {}
        } message: {
            Text(store.errorMessage ?? "")
        }
    }

    private var sidebar: some View {
        List(selection: $selectedPersonID) {
            ForEach(filteredPersons) { person in
                PersonRow(person: person, weaponCount: store.weapons(ownedBy: person.id).count)
                    .tag(person.id)
                    .contextMenu {
                        Button("Leihschein erstellen …", systemImage: "doc.badge.plus") {
                            loanFormRequest = EditorItem(value: person.id)
                        }
                        .disabled(store.persons.count < 2)
                        Divider()
                        Button("Löschen …", systemImage: "trash", role: .destructive) {
                            personPendingDeletion = person
                        }
                    }
            }
        }
        .searchable(text: $searchText, placement: .sidebar, prompt: "Suchen")
        .overlay {
            if store.persons.isEmpty {
                ContentUnavailableView {
                    Label("Noch keine Personen", systemImage: "person.2")
                } description: {
                    Text("Lege Leihgeber und Leihnehmer mit ihren Daten an.")
                } actions: {
                    Button("Person anlegen") { newPerson = EditorItem(value: Person()) }
                }
            } else if filteredPersons.isEmpty {
                ContentUnavailableView.search(text: searchText)
            }
        }
        .navigationTitle("Personen")
        #if os(macOS)
        .navigationSplitViewColumnWidth(min: 220, ideal: 260)
        #endif
        .toolbar {
            ToolbarItem {
                Button("Neue Person", systemImage: "person.badge.plus") {
                    newPerson = EditorItem(value: Person())
                }
                .keyboardShortcut("n")
                .help("Neue Person anlegen")
            }
        }
    }
}

private struct PersonRow: View {
    let person: Person
    let weaponCount: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(person.formalName)
            Text(weaponCount == 1 ? "1 Waffe" : "\(weaponCount) Waffen")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}
