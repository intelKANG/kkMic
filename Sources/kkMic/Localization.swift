import Foundation

public enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case system
    case zhHans = "zh-Hans"
    case en

    public var id: String { rawValue }

    public var resolvedIsEnglish: Bool {
        switch self {
        case .en:
            return true
        case .zhHans:
            return false
        case .system:
            guard let preferred = Locale.preferredLanguages.first?.lowercased() else {
                return true
            }
            return !preferred.hasPrefix("zh")
        }
    }

    public var menuTitle: String {
        switch self {
        case .system:
            return L10n.t("跟随系统", "System")
        case .zhHans:
            return "简体中文"
        case .en:
            return "English"
        }
    }
}

public enum L10n {
    public static let userDefaultsKey = "appLanguage"
    public static var overrideLanguageForTesting: AppLanguage? = nil

    public static var currentPreference: AppLanguage {
        if let override = overrideLanguageForTesting {
            return override
        }
        guard let raw = UserDefaults.standard.string(forKey: userDefaultsKey),
              let language = AppLanguage(rawValue: raw) else {
            return .system
        }
        return language
    }

    public static var isEnglish: Bool {
        currentPreference.resolvedIsEnglish
    }

    public static func t(_ zh: String, _ en: String) -> String {
        isEnglish ? en : zh
    }

    public static func f(_ zhFormat: String, _ enFormat: String, _ args: CVarArg...) -> String {
        String(format: isEnglish ? enFormat : zhFormat, arguments: args)
    }
}
