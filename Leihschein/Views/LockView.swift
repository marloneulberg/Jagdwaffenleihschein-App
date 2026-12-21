import SwiftUI

/// Shown until the database is unlocked. Asks for Touch ID right away.
struct LockView: View {
    let session: AppSession

    var body: some View {
        ContentUnavailableView {
            Label("Leihschein ist gesperrt", systemImage: "lock.fill")
        } description: {
            if let message = session.authenticationMessage {
                Text(message)
            } else {
                Text("Die Datenbank ist verschlüsselt. Entsperre sie mit \(session.biometryName).")
            }
        } actions: {
            Button("Entsperren") {
                Task { await session.unlock() }
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(isUnlocking)
        }
        .task {
            await session.unlock()
        }
    }

    private var isUnlocking: Bool {
        if case .unlocking = session.phase { return true }
        return false
    }
}

/// Shown when the database could not be opened after authentication.
struct DatabaseErrorView: View {
    let session: AppSession
    let message: String
    let canReset: Bool

    @State private var isConfirmingReset = false

    var body: some View {
        ContentUnavailableView {
            Label("Datenbank konnte nicht geöffnet werden", systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
        } actions: {
            if canReset {
                Button("Datenbank zurücksetzen …", role: .destructive) {
                    isConfirmingReset = true
                }
            }
        }
        .confirmationDialog("Datenbank zurücksetzen?", isPresented: $isConfirmingReset) {
            Button("Alle Daten löschen", role: .destructive) {
                session.resetDatabase()
            }
        } message: {
            Text("Die verschlüsselte Datenbank und ihr Schlüssel werden gelöscht. Danach startet Leihschein mit einer leeren Datenbank. Gesicherte Daten kannst du über „Ablage → Daten importieren …“ wiederherstellen.")
        }
    }
}
