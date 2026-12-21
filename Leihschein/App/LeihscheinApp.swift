import SwiftUI

@main
struct LeihscheinApp: App {
    /// The store, or the error that prevented opening the database.
    @State private var storeResult: Result<PersonStore, Error> = Result {
        PersonStore(database: try AppDatabase(url: AppDatabase.defaultURL()))
    }

    var body: some Scene {
        #if os(macOS)
        // A single `Window` (instead of a `WindowGroup`) makes the app quit when its
        // window is closed and removes the "New Window" command, so Cmd-N stays free
        // for "Neue Person".
        Window("Leihschein", id: "main") {
            rootView
        }
        .defaultSize(width: 1000, height: 720)
        .commands {
            CommandGroup(replacing: .importExport) {
                Button("Daten importieren …") {
                    NotificationCenter.default.post(name: .importData, object: nil)
                }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                Button("Daten exportieren …") {
                    NotificationCenter.default.post(name: .exportData, object: nil)
                }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                Divider()
                Button("Formularvorlage …") {
                    NotificationCenter.default.post(name: .showTemplateSetup, object: nil)
                }
                Button("Datenbank im Finder zeigen") {
                    if let url = try? AppDatabase.defaultURL() {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                }
            }
        }
        #else
        WindowGroup {
            rootView
        }
        #endif
    }

    @ViewBuilder
    private var rootView: some View {
        switch storeResult {
        case .success(let store):
            ContentView()
                .environment(store)
        case .failure(let error):
            ContentUnavailableView(
                "Datenbank konnte nicht geöffnet werden",
                systemImage: "exclamationmark.triangle",
                description: Text(error.localizedDescription)
            )
        }
    }
}
