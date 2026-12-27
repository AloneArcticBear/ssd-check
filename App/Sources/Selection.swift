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

/// Grund, warum ein frei gewählter Ordner gesperrt ist, sonst nil.
/// Erlaubt sind nur eigene Dateien, Apps und externe Laufwerke.
func protectionReason(_ path: String, home: String) -> String? {
    guard let inHome = relative(path, to: home) else {
        let parts = path.split(separator: "/")
        if parts.first == "Applications" {
            return parts.count == 2 ? nil : "Apps nur als Ganzes auswählen."
        }
        if parts.first == "Volumes" { return parts.count >= 3 ? nil : "Laufwerke sind geschützt." }
        if parts.starts(with: ["Users", "Shared"]), parts.count >= 3 { return nil }
        if parts.first == "Users", parts.count >= 2 { return "Gehört einem anderen Benutzer oder allen." }
        return "Gehört zu macOS."
    }

    let parts = inHome.split(separator: "/").map(String.init)
    guard let first = parts.first else { return "Das ist dein Home-Ordner." }
    if [".ssh", ".gnupg"].contains(first) { return "Enthält Schlüssel und Zugänge." }
    if first == ".Trash" { return "Der Papierkorb wird im Finder geleert." }
    let standard: Set<String> = ["Library", "Documents", "Desktop", "Downloads", "Movies", "Music",
                                 "Pictures", "Public", "Applications"]
    if parts.count == 1 { return standard.contains(first) ? "Standardordner. Öffnen und darin auswählen." : nil }

    if first == "Library" {
        let open: Set<String> = ["Application Support", "Caches", "Logs", "Developer", "Containers", "pnpm"]
        if !open.contains(parts[1]) { return "Wichtige Daten von macOS." }
        if parts.count == 2 { return "Öffnen und darin auswählen." }
        if parts[2].lowercased().hasPrefix("com.apple.") || Rules.systemData.contains(parts[2].lowercased()) {
            return "Wichtige Daten von macOS."
        }
    }
    return nil
}
