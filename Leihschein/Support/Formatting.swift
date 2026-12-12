import Foundation

/// German date formatting used in the UI and on the loan form.
nonisolated enum GermanDate {
    /// "12.12.2026"
    static func string(from date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "dd.MM.yyyy"
        return formatter.string(from: date)
    }
}
