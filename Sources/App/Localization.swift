import Foundation
import AppKit
import SwiftUI

/// In-app language preference. `.system` follows the user's preferred language; the explicit choices
/// switch the interface immediately without a relaunch.
enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case chinese
    case english

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: L10n.t("跟随系统")
        case .chinese: "中文"
        case .english: "English"
        }
    }

    /// Language code used for lookup and formatting once resolved.
    var resolvedCode: String {
        switch self {
        case .system:
            let preferred = Locale.preferredLanguages.first ?? "en"
            return preferred.lowercased().hasPrefix("zh") ? "zh-Hans" : "en"
        case .chinese:
            return "zh-Hans"
        case .english:
            return "en"
        }
    }

    var locale: Locale {
        Locale(identifier: resolvedCode)
    }
}

/// Colour appearance preference. `.system` follows macOS; the others override the whole app immediately.
enum AppearanceMode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: L10n.t("跟随系统")
        case .light: L10n.t("浅色")
        case .dark: L10n.t("深色")
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    func apply() {
        NSApplication.shared.appearance = nsAppearance
    }
}

/// Resolves interface strings from the string catalog for the selected language. Keys are the zh-Hans
/// source strings; English lives alongside them in `Localizable.xcstrings`.
enum L10n {
    private(set) static var language: AppLanguage = .system
    private static var bundles: [String: Bundle] = [:]

    static func setLanguage(_ language: AppLanguage) {
        self.language = language
    }

    static var effectiveCode: String { language.resolvedCode }

    private static func bundle(for code: String) -> Bundle? {
        if let cached = bundles[code] { return cached }
        guard let path = Bundle.main.path(forResource: code, ofType: "lproj"),
              let bundle = Bundle(path: path) else { return nil }
        bundles[code] = bundle
        return bundle
    }

    /// Returns the localized pattern for `key`, falling back to the key itself when no catalog is bundled
    /// (for example when running an unbundled binary).
    static func pattern(_ key: String) -> String {
        let code = effectiveCode
        guard let bundle = bundle(for: code) else { return key }
        return bundle.localizedString(forKey: key, value: key, table: nil)
    }

    static func t(_ key: String) -> String {
        pattern(key)
    }

    /// Formats a localized pattern that uses printf-style placeholders (e.g. `%@`, `%d`, `%.2f`).
    static func f(_ key: String, _ args: CVarArg...) -> String {
        String(format: pattern(key), locale: language.locale, arguments: args)
    }

    /// Substitutes sequential `%@` placeholders with plain string arguments in a single pass, so an
    /// argument that itself contains `%@` is inserted verbatim.
    static func f(_ key: String, _ args: [String]) -> String {
        let pattern = self.pattern(key)
        guard !args.isEmpty else { return pattern }
        let parts = pattern.components(separatedBy: "%@")
        guard parts.count > 1 else { return pattern }
        var result = parts[0]
        for (index, part) in parts.dropFirst().enumerated() {
            if index < args.count {
                result += args[index]
            }
            result += part
        }
        return result
    }
}

private struct LanguageRevisionKey: EnvironmentKey {
    static let defaultValue = 0
}

extension EnvironmentValues {
    /// Incremented by `MonitorModel` whenever the interface language changes. Views that only observe the
    /// helper (for example the service tab in Settings) read this so they re-evaluate their strings too.
    var languageRevision: Int {
        get { self[LanguageRevisionKey.self] }
        set { self[LanguageRevisionKey.self] = newValue }
    }
}

/// A localizable message captured at the moment an error occurs and resolved at display time, so switching
/// language also updates messages that are already on screen.
struct LocalizedText: Equatable {
    let key: String
    var arguments: [String] = []

    func resolve() -> String {
        L10n.f(key, arguments)
    }
}
