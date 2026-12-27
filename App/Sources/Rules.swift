//claude
import CoreServices
import Foundation

enum Category: String, CaseIterable, Identifiable {
    case caches = "Caches & Logs"
    case development = "Entwicklung"
    case apps = "Große Apps"
    case appData = "App-Daten & VMs"
    case models = "KI-Modelle"
    case backups = "Geräte-Backups"
    case files = "Große alte Dateien"
    case installers = "Installationsdateien"
    case trash = "Papierkorb"
    case own = "Eigene Auswahl"

    var id: String { rawValue }
    var title: String { t(rawValue) }

    var symbol: String {
        switch self {
        case .caches: return "shippingbox"
        case .development: return "hammer"
        case .apps: return "app.badge"
        case .appData: return "cube"
        case .models: return "brain"
        case .backups: return "iphone"
        case .files: return "doc"
        case .installers: return "opticaldiscdrive"
        case .trash: return "trash"
        case .own: return "hand.point.up.left"
        }
    }
}

/// Ein Löschvorschlag. safe = wird bei Bedarf automatisch neu erzeugt.
struct Suggestion: Identifiable {
    let id = UUID()
    let node: Node
    let path: String
    let category: Category
    let safe: Bool
    var leftover = false        // vermutlich Rest einer gelöschten App
    var size: Int64 { node.size }
    var title: String { makeTitle() }
    var hint: String { makeHint() }
    // Erst beim Anzeigen gebildet, damit ein Sprachwechsel sofort wirkt.
    private let makeTitle: () -> String
    private let makeHint: () -> String

    init(node: Node, path: String, category: Category, safe: Bool, title: @autoclosure @escaping () -> String,
         hint: @autoclosure @escaping () -> String, leftover: Bool = false) {
        self.node = node
        self.path = path
        self.category = category
        self.safe = safe
        self.leftover = leftover
        makeTitle = title
        makeHint = hint
    }
}

struct Rules {
    let home: String
    var minSize: Int64 = 50 * MB
    var maxAgeDays = 180
    var installed = InstalledApps()

    typealias Known = (category: Category, safe: Bool, title: String, hint: String)

    /// Bekannte Orte, relativ zum Home-Ordner. Der Hinweis beschreibt, was passiert,
    /// wenn der ganze Ordner in den Papierkorb kommt.
    static let known: [String: Known] = [
        ".Trash": (.trash, false, "Papierkorb", "Im Finder durchsehen und leeren."),
        ".npm/_cacache": (.development, true, "npm-Cache", "Wird bei Bedarf neu geladen."),
        ".gradle/caches": (.development, true, "Gradle-Cache", "Wird beim nächsten Build neu geladen."),
        ".cargo/registry": (.development, true, "Cargo-Registry", "Wird beim nächsten Build neu geladen."),
        ".m2/repository": (.development, false, "Maven-Repository",
                           "Meist neu ladbar, selbst installierte Pakete gehen verloren."),
        ".ollama/models": (.models, false, "Ollama-Modelle",
                           "Alle Modelle müssten neu geladen werden. Einzelne entfernst du mit 'ollama rm'."),
        ".cache/huggingface": (.models, false, "Hugging-Face-Modelle", "Modelle müssten neu geladen werden."),
        "Library/Caches/Homebrew": (.caches, true, "Homebrew-Cache", "Alte Downloads von Homebrew."),
        "Library/Caches/pip": (.caches, true, "pip-Cache", "Wird bei Bedarf neu geladen."),
        "Library/Caches/Yarn": (.caches, true, "Yarn-Cache", "Wird bei Bedarf neu geladen."),
        "Library/pnpm/store": (.development, false, "pnpm-Store",
                               "Alle Pakete müssten neu geladen werden."),
        "Library/Logs": (.caches, true, "App-Logs", "Nur Protokolle, höchstens für die Fehlersuche nötig."),
        "Library/Developer/Xcode/DerivedData": (.development, true, "Xcode DerivedData",
                                                "Wird beim nächsten Build neu erzeugt."),
        "Library/Developer/Xcode/iOS DeviceSupport": (.development, true, "iOS DeviceSupport",
                                                      "Wird beim Anschließen des Geräts neu erzeugt."),
        "Library/Developer/Xcode/Archives": (.development, false, "Xcode-Archive",
                                             "Enthält Builds und Symbole veröffentlichter Apps."),
        "Library/Developer/CoreSimulator/Devices": (.development, false, "iOS-Simulatoren",
                                                    "Entfernt alle Simulatoren samt ihrer Daten."),
        "Library/Application Support/MobileSync/Backup": (.backups, false, "iPhone-/iPad-Backups",
                                                          "Entfernt alle lokalen Backups deiner Geräte!"),
        "Library/Application Support/Autodesk/webdeploy": (.appData, false, "Autodesk webdeploy",
                                                           "Enthält die installierte Fusion-App! Sie funktioniert danach nicht mehr."),
        "Library/Application Support/Claude/vm_bundles": (.appData, false, "Claude VM-Bundles",
                                                          "Linux-VM für Cowork. Claude vorher beenden. Lokale VM-Daten gehen verloren."),
        "Library/Containers/com.docker.docker": (.development, false, "Docker",
                                                 "Entfernt alle Container, Images und Volumes samt Daten!"),
    ]

    /// Ordner von macOS selbst in Application Support, nie vorschlagen.
    static let systemData: Set<String> = [
        "addressbook", "animoji", "appstore", "baseband", "callhistorydb", "callhistorytransactions",
        "clouddocs", "contextstoreagent", "controlcenter", "crashreporter", "default.store", "differentialprivacy",
        "diskimages", "dock", "facetime", "familysettings", "fileprovider", "icloud", "icdd", "identityservicesd",
        "kerneltasks", "knowledge", "locationaccessstored", "mobilesync", "networkserviceproxy", "privacypreservingmeasurement",
        "quick look", "sesstorage", "stickersd", "syncservices", "tipsd", "transparencyd", "videosubscriptionsd"]

    private static let systemFolders: Set<String> = [
        "System", "Library", "private", "usr", "opt", "Applications", "bin", "sbin", "cores"]
    private static let packages = [".app", ".photoslibrary", ".musiclibrary", ".tvlibrary", ".fcpbundle",
                                   ".logicx", ".band", ".imovielibrary", ".sparsebundle", ".git"]
    private static let installerTypes = [".dmg", ".pkg", ".iso", ".xip"]

    /// Geht den Baum durch. Unter einem Treffer wird nicht weitergesucht,
    /// deshalb zählt die Summe nichts doppelt.
    func suggestions(for root: Node) -> [Suggestion] {
        var found: [Suggestion] = []
        var stack = [(root, root.path)]
        while let (node, path) = stack.popLast() {
            if node.size < minSize || node.kind == .smallFiles { continue }

            let inHome = relative(path, to: home)
            let parts = (inHome ?? path).split(separator: "/").map(String.init)
            if inHome == nil, let top = parts.first, Self.systemFolders.contains(top) { continue }
            // In Library und versteckten Ordnern gelten nur die festen Regeln.
            let isPrivate = parts.first == "Library" || parts.dropLast().contains { $0.hasPrefix(".") }

            if node.kind == .file {
                if !isPrivate, let hit = looseFile(node, path) { found.append(hit) }
                continue
            }
            if let hit = knownFolder(node, path, inHome) ?? (isPrivate ? nil : projectFolder(node, path)) {
                found.append(hit)
                continue
            }
            let name = node.name.lowercased()
            if Self.packages.contains(where: name.hasSuffix) { continue }
            for child in node.children { stack.append((child, join(path, child.name))) }
        }
        found += largeApps(root)
        return found.sorted { ($0.safe ? 0 : 1, -$0.size) < ($1.safe ? 0 : 1, -$1.size) }
    }

    private func join(_ path: String, _ name: String) -> String {
        path.hasSuffix("/") ? path + name : path + "/" + name
    }

    private func knownFolder(_ node: Node, _ path: String, _ inHome: String?) -> Suggestion? {
        guard let inHome else { return nil }
        if let known = Self.known[inHome] {
            return Suggestion(node: node, path: path, category: known.category, safe: known.safe,
                              title: t(known.title), hint: t(known.hint))
        }
        let folder = (inHome as NSString).deletingLastPathComponent
        if ["Library/Caches", ".cache"].contains(folder), !node.name.hasPrefix("com.apple.") {
            return Suggestion(node: node, path: path, category: .caches, safe: true, title: node.name,
                              hint: t("App vorher beenden. Der Cache wird neu aufgebaut."))
        }
        if folder == "Library/Application Support" { return appData(node, path, inHome) }
        return nil
    }

    /// Daten einzelner Apps. Nie "sicher", denn hier liegen auch Einstellungen und Projekte.
    private func appData(_ node: Node, _ path: String, _ inHome: String) -> Suggestion? {
        let name = node.name.lowercased()
        if name.hasPrefix("com.apple.") || Self.systemData.contains(name) { return nil }
        // Liegt darin ein bekannter großer Ordner, wird nur dieser vorgeschlagen.
        let hasKnown = Self.known.keys.contains { key in
            guard let rest = relative(key, to: inHome), !rest.isEmpty else { return false }
            var current: Node? = node
            for part in rest.split(separator: "/") {
                current = current?.children.first { $0.name == part }
            }
            return (current?.size ?? 0) >= minSize
        }
        if hasKnown { return nil }
        let leftover = !installed.matches(node.name)
        return Suggestion(node: node, path: path, category: .appData, safe: false, title: node.name,
                          hint: leftover
                              ? t("Keine passende App gefunden, vermutlich ein Rest. Trotzdem kurz hineinsehen.")
                              : t("Einstellungen und Daten einer App. Löschen setzt sie zurück. App vorher beenden."),
                          leftover: leftover)
    }

    /// Neu erzeugbare Ordner in Programmierprojekten.
    private func projectFolder(_ node: Node, _ path: String) -> Suggestion? {
        let siblings = node.parent?.markers ?? []
        func make(_ safe: Bool, _ title: String, _ hint: @autoclosure @escaping () -> String) -> Suggestion {
            Suggestion(node: node, path: path, category: .development, safe: safe, title: title, hint: hint())
        }
        if node.name == "node_modules", siblings.contains("package.json") {
            return make(true, "node_modules", t("Mit 'npm install' wiederherstellbar."))
        }
        if node.name == "target", siblings.contains("Cargo.toml") {
            return make(true, "Rust-Build", t("Mit 'cargo build' neu erzeugbar."))
        }
        if node.markers.contains("pyvenv.cfg") {
            return make(false, "Python-venv", t("Nur löschen, wenn es eine aktuelle requirements-Datei gibt."))
        }
        return nil
    }

    private func daysSince(_ time: Double) -> Int { Int((Date().timeIntervalSince1970 - time) / 86400) }

    private func looseFile(_ node: Node, _ path: String) -> Suggestion? {
        let name = node.name.lowercased()
        if Self.installerTypes.contains(where: name.hasSuffix) {
            return Suggestion(node: node, path: path, category: .installers, safe: false, title: node.name,
                              hint: t("Nach der Installation meist überflüssig."))
        }
        let days = daysSince(node.lastUsed)
        if node.size >= max(minSize, 500 * MB), days >= maxAgeDays {
            return Suggestion(node: node, path: path, category: .files, safe: false, title: node.name,
                              hint: t("Seit %1 Tagen nicht benutzt.", days))
        }
        return nil
    }

    /// Apps ab 500 MB, außer macOS weiß, dass sie kürzlich geöffnet wurden.
    private func largeApps(_ root: Node) -> [Suggestion] {
        let appFolders = ["/Applications", home + "/Applications"]
        var found: [Suggestion] = []
        var stack = [(root, root.path)]
        while let (node, path) = stack.popLast() {
            if node.kind != .folder || node.size < max(minSize, 500 * MB) { continue }
            let inside = appFolders.contains { relative(path, to: $0) != nil }
            let above = appFolders.contains { relative($0, to: path) != nil }
            if inside, node.name.lowercased().hasSuffix(".app") {
                var unusedDays: Int?
                if let item = MDItemCreate(nil, path as CFString),
                   let opened = MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date {
                    let days = daysSince(opened.timeIntervalSince1970)
                    if days < maxAgeDays { continue }
                    unusedDays = days
                }
                let unused = unusedDays
                found.append(Suggestion(node: node, path: path, category: .apps, safe: false,
                                        title: String(node.name.dropLast(4)),
                                        hint: unused.map { t("Seit %1 Tagen nicht geöffnet.", $0) }
                                            ?? t("Letzte Nutzung unbekannt.")))
            } else if inside || above {
                for child in node.children { stack.append((child, join(path, child.name))) }
            }
        }
        return found
    }

    /// Wichtige Ordner, die macOS für diese App sperrt.
    func blockedFolders(in root: Node) -> [String] {
        let important: Set<String> = ["Documents", "Desktop", "Downloads", "Movies", "Music", "Pictures", ".Trash"]
        var found: [String] = []
        var stack = [(root, root.path)]
        while let (node, path) = stack.popLast() {
            let inHome = relative(path, to: home)
            if node.unreadable, let inHome, important.contains(inHome) {
                found.append("~/" + inHome)
            } else if inHome == "" || relative(home, to: path) != nil {
                for child in node.children { stack.append((child, join(path, child.name))) }
            }
        }
        return found.sorted()
    }
}
