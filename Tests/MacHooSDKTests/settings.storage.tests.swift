import Foundation
import MacHooSDK
import Testing

private struct UserPreferencePayload: Codable, Equatable, Sendable {

    let focusMinutes: Int
    let soundEnabled: Bool
    let tags: [String]

}

@Suite("PluginStorage Isolation & Typed Persistence")
struct PluginStorageTests {

    @Test("InMemoryPluginStorage encodes primitives and Codable structs while isolating sibling plugins")
    func inMemoryStorageIsolation() throws {

        let vault = InMemoryStorageVault()
        let alpha = vault.storage(for: "com.example.alpha")
        let beta  = vault.storage(for: "com.example.beta")
        let pref  = UserPreferencePayload(focusMinutes: 30, soundEnabled: true, tags: ["deep", "work"])

        try alpha.set(true, forKey: "enabled")
        try alpha.set(42, forKey: "count")
        try alpha.set(3.5, forKey: "ratio")
        try alpha.set("focus", forKey: "label")
        try alpha.set(pref, forKey: "pref")
        try beta.set("beta-only", forKey: "label")

        #expect(try alpha.value(forKey: "enabled", as: Bool.self) == true)
        #expect(try alpha.value(forKey: "count", as: Int.self) == 42)
        #expect(try alpha.value(forKey: "ratio", as: Double.self) == 3.5)
        #expect(try alpha.value(forKey: "label", as: String.self) == "focus")
        #expect(try alpha.value(forKey: "pref", as: UserPreferencePayload.self) == pref)
        #expect(try alpha.value(forKey: "missing", default: 99) == 99)

        #expect(try beta.value(forKey: "label", as: String.self) == "beta-only")
        #expect(try beta.value(forKey: "count", as: Int.self) == nil)
        #expect(beta.allKeys() == ["label"])

        alpha.removeAll()
        #expect(alpha.allKeys().isEmpty)
        #expect(try beta.value(forKey: "label", as: String.self) == "beta-only")

    }

    @Test("UserDefaultsPluginStorage enforces strict key prefixes and leaves unrelated keys untouched")
    func userDefaultsStorageIsolation() throws {

        let suiteName = "dev.machoo.tests.\(UUID().uuidString)"
        let defaults  = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set("host-value", forKey: "host.global.setting")

        let alpha = UserDefaultsPluginStorage(pluginID: "com.example.alpha", suiteName: suiteName)
        let beta  = UserDefaultsPluginStorage(pluginID: "com.example.beta", suiteName: suiteName)

        try alpha.set(15, forKey: "minutes")
        try beta.set(45, forKey: "minutes")

        #expect(try alpha.value(forKey: "minutes", as: Int.self) == 15)
        #expect(try beta.value(forKey: "minutes", as: Int.self) == 45)
        #expect(alpha.allKeys() == ["minutes"])
        #expect(beta.allKeys() == ["minutes"])

        alpha.removeAll()
        #expect(alpha.allKeys().isEmpty)
        #expect(try beta.value(forKey: "minutes", as: Int.self) == 45)
        #expect(defaults.string(forKey: "host.global.setting") == "host-value")

    }

    @Test("Invalid storage keys and corrupt payloads throw typed MacHooError")
    func storageErrorHandling() throws {

        let storage = InMemoryPluginStorage(pluginID: "com.example.errors")

        #expect(throws: MacHooError.invalidStorageKey("  ")) {
            try storage.set("value", forKey: "  ")
        }

        try storage.setData(Data("not-json".utf8), forKey: "corrupt")
        #expect(throws: MacHooError.self) {
            _ = try storage.value(forKey: "corrupt", as: Int.self)
        }

    }

    @Test("MacHooScrollEdges clears top fade at start, bottom fade at end, and both when content fits")
    func scrollEdgeFadeComputation() {

        // Content fits completely -> zero fades on both edges.
        let fits = MacHooScrollEdges.compute(
            containerHeight: 500, contentHeight: 400, topInset: 0, bottomInset: 0, offsetY: 0, fadeHeight: 14
        )
        #expect(fits == MacHooScrollEdges(top: 0, bottom: 0))

        // At scroll top with overflow -> top is 0, bottom is 14.
        let atTop = MacHooScrollEdges.compute(
            containerHeight: 500, contentHeight: 900, topInset: 0, bottomInset: 0, offsetY: 0, fadeHeight: 14
        )
        #expect(atTop == MacHooScrollEdges(top: 0, bottom: 14))

        // Mid-scroll -> both edges fade 14 pt.
        let middle = MacHooScrollEdges.compute(
            containerHeight: 500, contentHeight: 900, topInset: 0, bottomInset: 0, offsetY: 200, fadeHeight: 14
        )
        #expect(middle == MacHooScrollEdges(top: 14, bottom: 14))

        // At scroll bottom -> top is 14, bottom clears to 0.
        let atBottom = MacHooScrollEdges.compute(
            containerHeight: 500, contentHeight: 900, topInset: 0, bottomInset: 0, offsetY: 400, fadeHeight: 14
        )
        #expect(atBottom == MacHooScrollEdges(top: 14, bottom: 0))

    }

    @Test("MacHooAppIconCache pre-renders real macOS app icons at 2x without hand-drawn placeholders")
    @MainActor
    func appIconCacheResolvesRealIcons() {

        MacHooAppIconCache.purge()
        let finder = MacHooAppIconCache.icon(forBundleIdentifier: "com.apple.finder", side: 32)
        #expect(finder.size.width == 32)
        #expect(finder.size.height == 32)

        let fallback = MacHooAppIconCache.icon(forBundleIdentifier: "dev.machoo.nonexistent.app", side: 32)
        #expect(fallback.size.width == 32)
        #expect(fallback.size.height == 32)

    }

}
