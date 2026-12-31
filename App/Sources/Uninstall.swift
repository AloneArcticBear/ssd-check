//claude
import Foundation

struct InstalledApp: Identifiable, Equatable {
    let path: String, name: String, identifier: String
    var id: String { path }
}

/// Angaben der App. iPhone-Apps auf dem Mac stecken eine Ebene tiefer in "Wrapper".
private func appInfo(_ path: String) -> NSDictionary? {
    if let info = NSDictionary(contentsOfFile: path + "/Contents/Info.plist") { return info }
    let inner = (try? FileManager.default.contentsOfDirectory(atPath: path + "/Wrapper"))?.first { $0.hasSuffix(".app") }
    return inner.flatMap { NSDictionary(contentsOfFile: path + "/Wrapper/" + $0 + "/Info.plist") }
}

/// Apps in "Programme", die man entfernen kann. Apps von macOS und SSD-Check selbst fehlen.
func removableApps(in folders: [String]) -> [InstalledApp] {
    let files = FileManager.default
    var found: [InstalledApp] = []
    var open = folders.map { ($0, 0) }
    while let (folder, depth) = open.popLast() {
        for name in (try? files.contentsOfDirectory(atPath: folder)) ?? [] where !name.hasPrefix(".") {
            let path = folder + "/" + name
            guard (try? files.attributesOfItem(atPath: path)[.type]) as? FileAttributeType == .typeDirectory else { continue }
            if name.lowercased().hasSuffix(".app") {
                let info = appInfo(path)
                let identifier = info?["CFBundleIdentifier"] as? String ?? ""
                if identifier.lowercased().hasPrefix("com.apple.") || identifier == "local.ssd-check" { continue }
                found.append(InstalledApp(path: path, name: String(name.dropLast(4)), identifier: identifier))
            } else if depth < 2 {
                open.append((path, depth + 1))
            }
        }
    }
    return found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
}

/// sure: Die eindeutige Kennung der App passt. Sonst stimmt nur der Name.
struct AppFile: Equatable {
    let path: String, sure: Bool
}

/// Einstellungen, Caches und Daten einer App in der eigenen Library.
func filesOf(_ app: InstalledApp, home: String, all: [InstalledApp]) -> [AppFile] {
    let id = app.identifier.lowercased(), name = app.name.lowercased()
    let hasID = id.split(separator: ".").count >= 2 && !id.hasPrefix("com.apple.")
    let others = all.filter { $0 != app }.map { $0.identifier.lowercased() }
    let shared = others.contains(id)            // dieselbe App liegt noch woanders

    /// Kennung selbst oder ein Teil davon ("kennung.helper"), der keiner anderen App gehört.
    func matchesID(_ text: String) -> Bool {
        guard hasID else { return false }
        if text == id { return true }
        return text.hasPrefix(id + ".") && !others.contains { $0.hasPrefix(id + ".") && (text == $0 || text.hasPrefix($0 + ".")) }
    }
    let places = ["Application Support", "Caches", "Logs", "Preferences", "Preferences/ByHost", "Containers", "Group Containers",
                  "Application Scripts", "Saved Application State", "HTTPStorages", "WebKit", "Cookies", "LaunchAgents"]
    let endings = [".plist", ".savedstate", ".binarycookies"]
    var found: [AppFile] = []
    for place in places {
        let folder = home + "/Library/" + place
        for entry in ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).sorted() {
            let path = folder + "/" + entry
            var text = entry.lowercased()
            if text.hasPrefix("com.apple.") || Rules.systemData.contains(text) || isHardLocked(path, home: home) { continue }
            if let ending = endings.first(where: text.hasSuffix) { text = String(text.dropLast(ending.count)) }
            let group = ["Group Containers", "Application Scripts"].contains(place) && hasID && text.hasSuffix("." + id)
            if matchesID(text) || group {
                found.append(AppFile(path: path, sure: !shared))
            } else if ["Application Support", "Caches", "Logs"].contains(place), name.count >= 3, text == name {
                found.append(AppFile(path: path, sure: false))
            }
        }
    }
    return found
}
