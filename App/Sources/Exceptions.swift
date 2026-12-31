//claude
import Foundation

/// Ordner und Dateien, die SSD-Check nie vorschlagen soll.
struct Exceptions {
    private(set) var paths: [String]

    init(_ paths: [String] = []) { self.paths = paths.sorted() }

    /// Auch ein Vorschlag, in dem eine Ausnahme liegt, fällt weg. Sonst ginge sie mit verloren.
    func covers(_ path: String) -> Bool {
        paths.contains { relative(path, to: $0) != nil || relative($0, to: path) != nil }
    }

    mutating func add(_ path: String) {
        if paths.contains(where: { relative(path, to: $0) != nil }) { return }
        paths = (paths.filter { relative($0, to: path) == nil } + [path]).sorted()
    }

    mutating func remove(_ path: String) { paths.removeAll { $0 == path } }
}
