import Foundation

/// The DJV template for tests. It is not part of the repository: copy the PDF from
/// the DJV website to `LeihscheinTests/Fixtures/Waffenausleihe_Vorlage.pdf` to run
/// the tests that need it. Without it, those tests are skipped.
nonisolated enum TemplateFixture {
    nonisolated private final class BundleToken {}

    static let url: URL? = Bundle(for: BundleToken.self)
        .url(forResource: "Waffenausleihe_Vorlage", withExtension: "pdf")

    static var isAvailable: Bool { url != nil }
}
