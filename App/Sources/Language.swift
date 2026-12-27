//claude
import Foundation

/// Sprachen der App. Deutsch steht im Quelltext, die anderen in "Languages/*.lproj".
enum Language {
    static let all: [(code: String, name: String)] = [
        ("de", "Deutsch"), ("en", "English"), ("fr", "Français"), ("es", "Español"), ("it", "Italiano")]

    private static let lock = NSLock()
    private static var active = "de"
    private static var texts: [String: String] = [:]

    static var current: String { lock.withLock { active } }

    /// Für Datum und Größen. Nur bei Englisch entscheidet die Region des Macs, etwa USA oder Großbritannien.
    static var locale: Locale {
        let code = current
        guard code == "en", let region = Locale.current.region else { return Locale(identifier: code) }
        return Locale(identifier: "en_\(region.identifier)")
    }

    /// In der App gewählte Sprache, nil = wie macOS.
    static var chosen: String? {
        guard let id = Bundle.main.bundleIdentifier,
              let list = UserDefaults.standard.persistentDomain(forName: id)?["AppleLanguages"] as? [String],
              let first = list.first else { return nil }
        return best(for: [first])
    }

    static func best(for wanted: [String]) -> String {
        Bundle.preferredLocalizations(from: all.map(\.code), forPreferences: wanted).first ?? "de"
    }

    /// Merkt sich die Wahl dort, wo auch die Systemeinstellungen sie ablegen.
    static func choose(_ code: String?) {
        if let code { UserDefaults.standard.set([code], forKey: "AppleLanguages") }
        else { UserDefaults.standard.removeObject(forKey: "AppleLanguages") }
        load()
    }

    static func load() {
        load(best(for: UserDefaults.standard.stringArray(forKey: "AppleLanguages") ?? []), from: Bundle.main.resourcePath ?? "")
    }

    static func load(_ code: String, from folder: String) {
        let file = URL(fileURLWithPath: "\(folder)/\(code).lproj/Localizable.strings")
        let loaded = code == "de" ? [:] : (try? NSDictionary(contentsOf: file, error: ())) as? [String: String] ?? [:]
        lock.withLock { active = code; texts = loaded }
    }

    static func text(_ key: String) -> String { lock.withLock { texts[key] } ?? key }
}

/// Übersetzt einen deutschen Text. %1, %2 … werden durch die weiteren Angaben ersetzt.
func t(_ key: String, _ values: Any...) -> String {
    let text = Language.text(key)
    if values.isEmpty { return text }
    var result = ""
    var rest = Substring(text)
    while let mark = rest.firstIndex(of: "%") {
        let next = rest.index(after: mark)
        result += rest[..<mark]
        if next < rest.endIndex, let number = rest[next].wholeNumberValue, values.indices.contains(number - 1) {
            result += "\(values[number - 1])"
            rest = rest[rest.index(after: next)...]
        } else {
            result += "%"
            rest = rest[next...]
        }
    }
    return result + rest
}

func formatted(_ size: Int64) -> String {
    size.formatted(.byteCount(style: .file, spellsOutZero: false).locale(Language.locale))
}
