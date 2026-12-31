//claude
import Foundation

/// Ordnergrößen eines Scans, damit spätere Scans zeigen können, was gewachsen ist.
struct ScanRecord: Codable, Identifiable {
    var number = 0                  // Reihenfolge. Auf die Uhr ist kein Verlass, sie kann verstellt sein.
    let date: Date
    let root: String
    let total: Int64
    let fullAccess: Bool
    let folders: [String: Int64]    // Pfad relativ zum gescannten Ordner
    var id: Int { number }

    static let smallest: Int64 = 5 * MB

    init(_ node: Node, date: Date = Date(), fullAccess: Bool) {
        self.date = date
        self.fullAccess = fullAccess
        root = node.path
        total = node.size
        var folders: [String: Int64] = [:]
        var stack = [(node, "")]
        while let (current, path) = stack.popLast() {
            folders[path] = current.size
            for child in current.children where child.kind == .folder && child.size >= Self.smallest {
                stack.append((child, path.isEmpty ? child.name : path + "/" + child.name))
            }
        }
        self.folders = folders
    }
}

struct Change: Identifiable, Equatable {
    let path: String        // voller Pfad
    let before: Int64, now: Int64
    let delta: Int64
    let partly: Bool        // Rest neben Unterordnern, die selbst in der Liste stehen
    var id: String { path }
}

/// Was sich verändert hat. Nennt den tiefsten Ordner, der es erklärt, damit nichts doppelt zählt.
func changes(from old: ScanRecord, to new: ScanRecord, atLeast limit: Int64 = 20 * MB) -> [Change] {
    var inside: [String: Set<String>] = [:]
    for path in Set(old.folders.keys).union(new.folders.keys) where !path.isEmpty {
        inside[(path as NSString).deletingLastPathComponent, default: []].insert(path)
    }
    func delta(_ path: String) -> Int64 { (new.folders[path] ?? 0) - (old.folders[path] ?? 0) }
    var found: [Change] = []
    var stack = [""]
    while let path = stack.popLast() {
        // Auch bei gleicher Summe hineinsehen: Ein Ordner kann gewachsen, ein anderer geschrumpft sein.
        let children = inside[path] ?? []
        stack += children
        let big = children.filter { abs(delta($0)) >= limit }
        let rest = delta(path) - big.reduce(0) { $0 + delta($1) }
        if abs(rest) >= limit {
            let full = path.isEmpty ? new.root : new.root.hasSuffix("/") ? new.root + path : new.root + "/" + path
            found.append(Change(path: full, before: old.folders[path] ?? 0, now: new.folders[path] ?? 0, delta: rest, partly: !big.isEmpty))
        }
    }
    return found.sorted { (abs($0.delta), $1.path) > (abs($1.delta), $0.path) }
}

/// Bewahrt die letzten Scans auf, nur auf diesem Mac.
struct ScanHistory {
    let folder: URL
    var keep = 10

    init(home: String) { folder = URL(fileURLWithPath: home + "/Library/Application Support/SSD-Check/Verlauf") }

    private func files() -> [(number: Int, url: URL)] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .compactMap { url in
                guard url.pathExtension == "json", let number = Int(url.deletingPathExtension().lastPathComponent) else { return nil }
                return (number, url)
            }
            .sorted { $0.number > $1.number }
    }

    private func load(_ url: URL) -> ScanRecord? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(ScanRecord.self, from: $0) }
    }

    /// Frühere Scans desselben Ordners, neueste zuerst.
    func records(of root: String) -> [ScanRecord] { files().compactMap { load($0.url) }.filter { $0.root == root } }

    /// Speichert den Scan und wirft die ältesten desselben Ordners weg.
    func save(_ record: ScanRecord) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var record = record
        record.number = (files().first?.number ?? 0) + 1
        let url = folder.appendingPathComponent("\(record.number).json")
        try JSONEncoder().encode(record).write(to: url, options: .atomic)
        for old in records(of: record.root).dropFirst(keep) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent("\(old.number).json"))
        }
    }

    func clear() { for file in files() { try? FileManager.default.removeItem(at: file.url) } }
}
