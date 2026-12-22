import Testing
import Foundation
@testable import AwetEngine

@Suite(.serialized) final class AppLanguagePreferencesTests {
    @Test func addedLanguagesUseExpectedIdentifiers() {
        #expect((AppLanguage.german.rawValue) == ("de"))
        #expect((AppLanguage.italian.rawValue) == ("it"))
        #expect((AppLanguage.italian.displayName) == ("Italian"))
        #expect((AppLanguage.russian.rawValue) == ("ru"))
        #expect((AppLanguage.ukrainian.rawValue) == ("uk"))
        #expect(AppLanguage.allCases.contains(.german))
        #expect(AppLanguage.allCases.contains(.italian))
        #expect(AppLanguage.allCases.contains(.russian))
        #expect(AppLanguage.allCases.contains(.ukrainian))
    }

    @Test func applyCustomLanguageSetsAppleLanguagesAndPreservesLocale() {
        let defaults = MemoryDefaults()
        defaults.set("pt_BR", forKey: "AppleLocale")

        AppLanguagePreferences.apply(.english, defaults: defaults)

        #expect((defaults.array(forKey: "AppleLanguages") as? [String]) == (["en"]))
        #expect((defaults.string(forKey: "AppleLocale")) == ("pt_BR"))
    }

    @Test func applyAddedLanguagesSetsAppleLanguages() {
        let defaults = MemoryDefaults()

        AppLanguagePreferences.apply(.german, defaults: defaults)
        #expect((defaults.array(forKey: "AppleLanguages") as? [String]) == (["de"]))

        AppLanguagePreferences.apply(.italian, defaults: defaults)
        #expect((defaults.array(forKey: "AppleLanguages") as? [String]) == (["it"]))

        AppLanguagePreferences.apply(.russian, defaults: defaults)
        #expect((defaults.array(forKey: "AppleLanguages") as? [String]) == (["ru"]))

        AppLanguagePreferences.apply(.ukrainian, defaults: defaults)
        #expect((defaults.array(forKey: "AppleLanguages") as? [String]) == (["uk"]))
    }

    @Test func applySystemLanguageRemovesAppleLanguagesAndPreservesLocale() {
        let defaults = MemoryDefaults()
        defaults.set(["en"], forKey: "AppleLanguages")
        defaults.set("pt_BR", forKey: "AppleLocale")

        AppLanguagePreferences.apply(.system, defaults: defaults)

        #expect(defaults.object(forKey: "AppleLanguages") == nil)
        #expect((defaults.string(forKey: "AppleLocale")) == ("pt_BR"))
    }
}
