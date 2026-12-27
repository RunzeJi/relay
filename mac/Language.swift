import Foundation

enum Strings {
    static var preference = UserDefaults.standard.string(forKey: "RelayLanguage") ?? "system"
    static var lang: String {
        if preference != "system" { return preference }
        let language = Locale.preferredLanguages.first ?? "en"
        return language.hasPrefix("zh") && !language.hasPrefix("zh-Hant") ? "zh-Hans" : "en"
    }
    static let english: [String: String] = {
        let url = Bundle.main.url(forResource: "en", withExtension: "json")!
        return try! JSONDecoder().decode([String: String].self, from: Data(contentsOf: url))
    }()
}

func L(_ key: String) -> String {
    Strings.lang == "en" ? (Strings.english[key] ?? key) : key
}
