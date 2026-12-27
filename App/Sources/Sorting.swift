//claude
import AppKit
import CoreServices

/// Sortierungen wie im Finder, dazu "Name rückwärts gelesen".
enum SortMode: String, CaseIterable, Identifiable {
    case name = "Name"
    case reversedName = "Name rückwärts gelesen"
    case kind = "Art"
    case app = "Programm"
    case opened = "Zuletzt geöffnet"
    case added = "Hinzugefügt am"
    case modified = "Änderungsdatum"
    case created = "Erstellungsdatum"
    case size = "Größe"
    case tags = "Tags"

    var id: String { rawValue }
    var title: String { t(rawValue) }

    /// Übliche Richtung: Text von A bis Z, Datum und Größe mit dem höchsten Wert zuerst.
    var ascendingByDefault: Bool {
        switch self {
        case .name, .reversedName, .kind, .app, .tags: return true
        case .opened, .added, .modified, .created, .size: return false
        }
    }
}

/// Zusätzliche Angaben, die erst beim Öffnen eines Ordners geladen werden.
struct Details {
    var kind: String?
    var app: String?
    var opened: Date?
    var added: Date?
    var modified: Date?
    var created: Date?
    var tags: [String] = []

    static func load(_ path: String, isFolder: Bool) -> Details {
        let url = URL(fileURLWithPath: path)
        var details = Details()
        let keys: Set<URLResourceKey> = [.localizedTypeDescriptionKey, .contentAccessDateKey, .addedToDirectoryDateKey,
                                         .contentModificationDateKey, .creationDateKey, .tagNamesKey]
        if let values = try? url.resourceValues(forKeys: keys) {
            details.kind = values.localizedTypeDescription
            details.opened = values.contentAccessDate
            details.added = values.addedToDirectoryDate
            details.modified = values.contentModificationDate
            details.created = values.creationDate
            details.tags = values.tagNames ?? []
        }
        // Spotlight kennt das echte "Zuletzt geöffnet". Ohne Eintrag bleibt der letzte Zugriff.
        if let item = MDItemCreate(nil, path as CFString),
           let used = MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date {
            details.opened = used
        }
        if !isFolder, let app = NSWorkspace.shared.urlForApplication(toOpen: url) {
            details.app = app.deletingPathExtension().lastPathComponent
        }
        return details
    }
}

func sortNodes(_ nodes: [Node], by mode: SortMode, ascending: Bool, details: [Node.ID: Details]) -> [Node] {
    func byText(_ key: (Node) -> String?) -> [Node] {
        ordered(nodes, ascending, key) { $0.localizedStandardCompare($1) }
    }
    func byDate(_ key: (Details) -> Date?) -> [Node] {
        ordered(nodes, ascending, { details[$0.id].flatMap(key) }) { $0.compare($1) }
    }
    switch mode {
    case .name: return byText { $0.name }
    case .reversedName: return byText { String($0.name.reversed()) }
    case .kind: return byText { details[$0.id]?.kind }
    case .app: return byText { details[$0.id]?.app }
    case .tags: return byText { details[$0.id].flatMap { $0.tags.isEmpty ? nil : $0.tags.joined(separator: ", ") } }
    case .opened: return byDate(\.opened)
    case .added: return byDate(\.added)
    case .modified: return byDate(\.modified)
    case .created: return byDate(\.created)
    case .size: return ordered(nodes, ascending, { $0.size }) { $0 < $1 ? .orderedAscending : $0 > $1 ? .orderedDescending : .orderedSame }
    }
}

/// Einträge ohne Wert stehen immer am Ende, bei Gleichstand entscheidet der Name.
private func ordered<Key>(_ nodes: [Node], _ ascending: Bool, _ key: (Node) -> Key?,
                          _ compare: (Key, Key) -> ComparisonResult) -> [Node] {
    let pairs = nodes.map { (node: $0, key: $0.kind == .smallFiles && !(Key.self == Int64.self) ? nil : key($0)) }
    return pairs.sorted { left, right in
        switch (left.key, right.key) {
        case (nil, nil): break
        case (nil, _): return false
        case (_, nil): return true
        case (let a?, let b?):
            let result = compare(a, b)
            if result != .orderedSame { return result == (ascending ? .orderedAscending : .orderedDescending) }
        }
        return left.node.name.localizedStandardCompare(right.node.name) == .orderedAscending
    }.map(\.node)
}
