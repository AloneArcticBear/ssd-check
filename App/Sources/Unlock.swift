//claude
import Foundation

/// Bleibt immer gesperrt, auch nach allen Warnungen: macOS selbst, ganze Benutzerordner und was ein
/// Konto unbrauchbar macht. Nur ausdrücklich Genanntes lässt sich freischalten, alles Unbekannte nicht.
func isHardLocked(_ path: String, home: String) -> Bool {
    let parts = (relative(path, to: home) ?? path).lowercased().split(separator: "/").map(String.init)
    if parts.contains(where: { $0 == "." || $0 == ".." }) { return true }
    guard relative(path, to: home) != nil else {
        switch parts.first {
        case "applications": return parts.count < 3
        case "opt": return parts.count < 2
        case "usr": return parts.count < 3 || parts[1] != "local"
        case "library":
            return parts.count < 3 || !["application support", "caches", "logs", "developer"].contains(parts[1])
                || parts[2].hasPrefix("com.apple.") || ["apple", "crashreporter"].contains(parts[2])
        default: return true
        }
    }
    guard let first = parts.first else { return true }
    if first == ".trash" { return true }
    if first != "library" {
        // Die Standardordner schützt macOS auch selbst vor dem Löschen.
        return parts.count == 1 && ["documents", "desktop", "downloads", "movies", "music", "pictures", "public"].contains(first)
    }
    guard parts.count > 1 else { return true }
    if ["keychains", "accounts", "security", "identityservices"].contains(parts[1]) { return true }
    let whole: Set<String> = ["application support", "application scripts", "containers", "group containers", "daemon containers",
                              "preferences", "caches", "mobile documents", "cloudstorage"]
    return parts.count == 2 && whole.contains(parts[1])
}

/// Löschen in diesen Ordnern wirkt auch in der Cloud.
func isInCloud(_ path: String, home: String) -> Bool {
    ["Mobile Documents", "CloudStorage"].contains { relative(path, to: home + "/Library/" + $0) != nil }
}
