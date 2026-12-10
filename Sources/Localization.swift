import Foundation

enum AppLanguage: String, CaseIterable {
    case system
    case english = "en"
    case simplifiedChinese = "zh-Hans"
}

enum L10n {
    private static let preferenceKey = "appLanguage"

    static var language: AppLanguage {
        get { savedLanguage(in: .standard) }
        set { saveLanguage(newValue, in: .standard) }
    }

    static var resolvedLanguage: AppLanguage {
        resolve(selection: language, preferredLanguages: Locale.preferredLanguages)
    }

    static func resolve(selection: AppLanguage, preferredLanguages: [String]) -> AppLanguage {
        guard selection == .system else { return selection }
        let first = preferredLanguages.first?.lowercased() ?? ""
        return first == "zh" || first.hasPrefix("zh-") ? .simplifiedChinese : .english
    }

    static func localizedBundle(in bundle: Bundle = .main) -> Bundle {
        for identifier in [resolvedLanguage.rawValue, AppLanguage.english.rawValue] {
            if let path = bundle.path(forResource: identifier, ofType: "lproj"),
               let localized = Bundle(path: path) {
                return localized
            }
        }
        return bundle
    }

    static func text(_ key: String, _ args: CVarArg...) -> String {
        let value = localizedBundle().localizedString(forKey: key, value: nil, table: nil)
        guard !args.isEmpty else { return value }
        return String(format: value, locale: Locale(identifier: resolvedLanguage.rawValue), arguments: args)
    }

    // 测试使用独立 suite，不修改用户的真实语言偏好。
    static func savedLanguage(in defaults: UserDefaults) -> AppLanguage {
        guard let value = defaults.string(forKey: preferenceKey),
              let selection = AppLanguage(rawValue: value) else { return .system }
        return selection
    }

    static func saveLanguage(_ selection: AppLanguage, in defaults: UserDefaults) {
        defaults.set(selection.rawValue, forKey: preferenceKey)
    }
}
