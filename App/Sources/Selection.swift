//claude
import Foundation

/// Alles Angekreuzte, nach Pfad. Liegt ein Eintrag in einem anderen, zählt nur der
/// äußere, damit nichts doppelt gerechnet oder verschoben wird.
struct Selection {
    private(set) var items: [String: Suggestion] = [:]

    var isEmpty: Bool { items.isEmpty }
    var count: Int { items.count }
    var size: Int64 { items.values.reduce(0) { $0 + $1.size } }
    var sorted: [Suggestion] { items.values.sorted { $0.size > $1.size } }

    func contains(_ path: String) -> Bool { items[path] != nil }

    /// Liegt der Pfad in einem angekreuzten Ordner?
    func covers(_ path: String) -> Bool {
        items.keys.contains { $0 != path && relative(path, to: $0) != nil }
    }

    mutating func set(_ item: Suggestion, _ on: Bool) {
        guard on else { items[item.path] = nil; return }
        if covers(item.path) { return }
        items = items.filter { relative($0.key, to: item.path) == nil }
        items[item.path] = item
    }

    mutating func clear() { items = [:] }
}

/// Ordner direkt in "Library", die macOS selbst braucht (klein geschrieben).
/// Alles andere dort stammt von Programmen und ist auswählbar.
private let systemLibrary: Set<String> = [
    "accessibility", "accounts", "appleaccount", "applemediaservices", "application", "application scripts", "assistant",
    "assistants", "audio", "autosave information", "biome", "calendars", "callservices", "cloudstorage", "colorpickers",
    "colors", "colorsync", "compositions", "contacts", "containermanager", "cookies", "corefollowup", "coredata",
    "daemon containers", "dataaccess", "datadeliveryservices", "des", "donotdisturb", "duetexpertcenter", "extensions",
    "favorites", "filters", "finance", "financebackup", "fontcollections", "fonts", "frontboard", "gamekit",
    "group containers", "groupcontainersalias", "health", "homeenergyd", "homekit", "httpstorages", "icloud",
    "identityservices", "input methods", "intelligenceplatform", "intents", "internet plug-ins", "itunes", "keyboard",
    "keyboard layouts", "keyboardservices", "keychains", "languagemodeling", "launchagents", "launchdaemons",
    "lockdownmode", "mail", "maps", "mediaanalysis", "messages", "metadata", "mobile documents", "mobiledevice", "news",
    "notes", "passes", "pdf services", "personalizationportrait", "photos", "ppm", "preferencepanes", "preferences",
    "printers", "privatecloudcompute", "quicklook", "receipts", "reminders", "responsekit", "safari",
    "safarisafebrowsing", "safarisandboxbroker", "saved application state", "screen savers", "screenrecordings",
    "scripting additions", "scripts", "security", "services", "sharing", "shortcuts", "sounds", "speech", "spelling",
    "spotlight", "staging", "statuskit", "studentd", "suggestions", "syncedpreferences", "syncservices", "translation",
    "trial", "unifiedassetframework", "voicememos", "voices", "wallet", "weather", "webkit", "widgets", "workflows"]

/// Grund, warum ein frei gewählter Ordner gesperrt ist, sonst nil.
/// Erlaubt sind nur eigene Dateien, Apps und externe Laufwerke.
func protectionReason(_ path: String, home: String) -> String? {
    guard let inHome = relative(path, to: home) else {
        let parts = path.split(separator: "/")
        if parts.first == "Applications" {
            return parts.count == 2 ? nil : t("Apps nur als Ganzes auswählen.")
        }
        if parts.first == "Volumes" { return parts.count >= 3 ? nil : t("Laufwerke sind geschützt.") }
        if parts.starts(with: ["Users", "Shared"]), parts.count >= 3 { return nil }
        if parts.first == "Users", parts.count >= 2 { return t("Gehört einem anderen Benutzer oder allen.") }
        return t("Gehört zu macOS.")
    }

    let parts = inHome.split(separator: "/").map(String.init)
    guard let first = parts.first else { return t("Das ist dein Home-Ordner.") }
    if [".ssh", ".gnupg"].contains(first) { return t("Enthält Schlüssel und Zugänge.") }
    if first == ".Trash" { return t("Der Papierkorb wird im Finder geleert.") }
    let standard: Set<String> = ["Library", "Documents", "Desktop", "Downloads", "Movies", "Music",
                                 "Pictures", "Public", "Applications"]
    if parts.count == 1 { return standard.contains(first) ? t("Standardordner. Öffnen und darin auswählen.") : nil }

    if first == "Library" {
        let open: Set<String> = ["Application Support", "Caches", "Logs", "Developer", "Containers", "pnpm"]
        if !open.contains(parts[1]) {
            let name = parts[1].lowercased()
            let system = systemLibrary.contains(name) || Rules.systemData.contains(name)
                || name.hasPrefix(".") || name.hasPrefix("com.apple.")
            return system ? t("Wichtige Daten von macOS.") : nil
        }
        if parts.count == 2 { return t("Öffnen und darin auswählen.") }
        if parts[2].lowercased().hasPrefix("com.apple.") || Rules.systemData.contains(parts[2].lowercased()) {
            return t("Wichtige Daten von macOS.")
        }
    }
    return nil
}

/// Ordner, die als Ganzes gesperrt sind, in denen man aber einzeln auswählen kann.
func isContainer(_ path: String, home: String) -> Bool {
    guard let inHome = relative(path, to: home) else { return path == "/Applications" || relative(home, to: path) != nil }
    return ["", "Library", "Documents", "Desktop", "Downloads", "Movies", "Music", "Pictures", "Public", "Applications", "Library/Application Support",
            "Library/Caches", "Library/Logs", "Library/Developer", "Library/Containers"].contains(inHome)
}
