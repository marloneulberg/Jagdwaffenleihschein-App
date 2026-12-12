import SwiftUI

@main
struct LeihscheinApp: App {
    /// The store, or the error that prevented opening the database.
    @State private var storeResult: Result<PersonStore, Error> = Result {
        PersonStore(database: try AppDatabase(url: AppDatabase.defaultURL()))
    }

    var body: some Scene {
        WindowGroup {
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
        #if os(macOS)
        .defaultSize(width: 1000, height: 720)
        .commands {
            CommandGroup(after: .importExport) {
                Button("Datenbank im Finder zeigen") {
                    if let url = try? AppDatabase.defaultURL() {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                }
            }
        }
        #endif
    }
}
