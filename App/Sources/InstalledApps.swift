//claude
import Foundation

/// Kennt die installierten Apps, um Reste gelöschter Apps zu erkennen.
struct InstalledApps {
    var names: [String] = []        // "UltiMaker Cura"
    var identifiers: [String] = []  // "com.jetbrains.pycharm"
    var toolFolders: [String] = []  // Ordner mit Terminal-Programmen

    static func load(home: String) -> InstalledApps {
        var apps = InstalledApps()
        apps.toolFolders = ["/opt/homebrew/bin", "/usr/local/bin", home + "/.local/bin", home + "/.cargo/bin"]
        let files = FileManager.default
        var folders = ["/Applications", home + "/Applications", "/System/Applications"].map { ($0, 0) }
        while let (folder, depth) = folders.popLast() {
            for name in (try? files.contentsOfDirectory(atPath: folder)) ?? [] {
                let path = folder + "/" + name
                if name.lowercased().hasSuffix(".app") {
                    apps.names.append(String(name.dropLast(4)))
                    if let id = Bundle(path: path)?.bundleIdentifier { apps.identifiers.append(id) }
                } else if depth < 2 {
                    var isFolder: ObjCBool = false
                    if files.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue {
                        folders.append((path, depth + 1))
                    }
                }
            }
        }
        return apps
    }

    /// Gehört dieser Datenordner zu einer installierten App oder einem Terminal-Programm?
    func matches(_ folder: String) -> Bool {
        let key = Self.simplified(folder)
        if key.count < 3 { return true }    // zu kurz für eine Aussage
        for name in names {
            let app = Self.simplified(name)
            if app == key { return true }
            if min(app.count, key.count) >= 4, app.hasPrefix(key) || key.hasPrefix(app) { return true }
            if name.split(separator: " ").contains(where: { Self.simplified(String($0)) == key }) { return true }
        }
        for id in identifiers {
            if folder.lowercased().hasPrefix(id.lowercased()) { return true }
            if id.split(separator: ".").contains(where: { Self.simplified(String($0)) == key }) { return true }
        }
        return toolFolders.contains { FileManager.default.fileExists(atPath: $0 + "/" + folder.lowercased()) }
    }

    private static func simplified(_ text: String) -> String {
        String(text.lowercased().filter { $0.isLetter || $0.isNumber })
    }
}
