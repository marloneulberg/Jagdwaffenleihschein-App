import SwiftUI

@main
struct LeihscheinApp: App {
    /// Locks the encrypted database until the user authenticates.
    @State private var session = AppSession()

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
        switch session.phase {
        case .locked, .unlocking:
            LockView(session: session)
        case .unlocked(let store):
            ContentView()
                .environment(store)
        case .failed(let message, let canReset):
            DatabaseErrorView(session: session, message: message, canReset: canReset)
        }
    }
}
