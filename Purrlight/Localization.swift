import Foundation

enum AppLanguage: String, CaseIterable, Identifiable {
    case english = "en"
    case russian = "ru"
    static let preferenceKey = "interfaceLanguage"
    static let didChange = Notification.Name("PurrlightInterfaceLanguageChanged")
    var id: String { rawValue }
    var name: String { self == .english ? "English" : "Русский" }
    var locale: Locale { Locale(identifier: rawValue) }
    static func load(from defaults: UserDefaults = .standard) -> AppLanguage {
        defaults.string(forKey: preferenceKey).flatMap(Self.init(rawValue:)) ?? .english
    }
    static var current: AppLanguage { load() }
}

enum L10n {
    private static let bundles = Dictionary(uniqueKeysWithValues: AppLanguage.allCases.compactMap { language -> (AppLanguage, Bundle)? in
        guard let path = Bundle.main.path(forResource: language.rawValue, ofType: "lproj"),
              let bundle = Bundle(path: path) else { return nil }
        return (language, bundle)
    })

    static func text(_ key: String, language: AppLanguage = .current) -> String {
        guard let bundle = bundles[language] else { return key }
        return bundle.localizedString(forKey: key, value: key, table: "Localizable")
    }
    static func format(_ key: String, _ arguments: CVarArg..., language: AppLanguage = .current) -> String {
        String(format: text(key, language: language), locale: language.locale, arguments: arguments)
    }
}
