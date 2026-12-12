import Foundation

/// A firearm owned by a `Person`, mirroring the "Waffe" section of the form.
nonisolated struct Weapon: Identifiable, Hashable, Sendable {
    /// SQLite row id. `0` means the weapon has not been saved yet.
    var id: Int64 = 0
    var ownerID: Int64
    /// Type of firearm, e.g. "Repetierbüchse".
    var kind: String = ""
    /// Manufacturer and model in a single field.
    var manufacturerModel: String = ""
    var caliber: String = ""
    var serialNumber: String = ""

    var isPersisted: Bool { id != 0 }

    var isValid: Bool {
        [kind, manufacturerModel, caliber, serialNumber].allSatisfy { !$0.trimmed.isEmpty }
    }

    /// Short one-line description for pickers and lists.
    var summary: String {
        let details = [caliber, "Nr. \(serialNumber)"].filter { !$0.trimmed.isEmpty }.joined(separator: ", ")
        return "\(kind) – \(manufacturerModel) (\(details))"
    }

    func trimmed() -> Weapon {
        var copy = self
        copy.kind = kind.trimmed
        copy.manufacturerModel = manufacturerModel.trimmed
        copy.caliber = caliber.trimmed
        copy.serialNumber = serialNumber.trimmed
        return copy
    }

    /// Common firearm types offered as suggestions in the editor (UI is German).
    static let suggestedKinds = [
        "Repetierbüchse",
        "Selbstladebüchse",
        "Kipplaufbüchse",
        "Flinte",
        "Bockdoppelflinte",
        "Bockbüchsflinte",
        "Drilling",
        "Kurzwaffe (Pistole)",
        "Kurzwaffe (Revolver)",
    ]
}
