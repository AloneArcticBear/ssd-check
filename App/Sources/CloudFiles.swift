//claude
import Foundation

/// Orte, an denen iCloud-Dateien liegen können.
let cloudFolders = ["Library/Mobile Documents", "Documents", "Desktop"]

/// Große Dateien an diesen Orten. Ob sie wirklich in iCloud liegen, prüft isSafeToEvict.
func cloudCandidates(_ root: Node, home: String, minSize: Int64 = 10 * MB) -> [Node] {
    var found: [Node] = []
    var stack = [(root, root.path)]
    let places = cloudFolders.map { home + "/" + $0 }
    while let (node, path) = stack.popLast() {
        if node.size < minSize || node.kind == .smallFiles { continue }
        let inside = places.contains { relative(path, to: $0) != nil }
        guard inside || places.contains(where: { relative($0, to: path) != nil }) else { continue }
        if node.kind == .file { if inside { found.append(node) }; continue }
        for child in node.children { stack.append((child, path.hasSuffix("/") ? path + child.name : path + "/" + child.name)) }
    }
    return found
}

/// Nur vollständig hochgeladene Dateien ohne Konflikt, die gerade auf dem Mac liegen.
func isSafeToEvict(_ path: String) -> Bool {
    let url = URL(fileURLWithPath: path)
    guard let values = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemIsUploadedKey, .ubiquitousItemIsUploadingKey,
                                                         .ubiquitousItemDownloadingStatusKey, .ubiquitousItemHasUnresolvedConflictsKey]) else { return false }
    return values.isUbiquitousItem == true && values.ubiquitousItemIsUploaded == true && values.ubiquitousItemIsUploading != true
        && values.ubiquitousItemHasUnresolvedConflicts != true && values.ubiquitousItemDownloadingStatus == .current
}

func systemEvict(_ path: String) throws { try FileManager.default.evictUbiquitousItem(at: URL(fileURLWithPath: path)) }

/// Entfernt die Datei nur vom Mac. Prüft direkt davor noch einmal, ob sie sicher in iCloud liegt.
func evict(_ path: String, isSafe: (String) -> Bool = isSafeToEvict, using remove: (String) throws -> Void = systemEvict) throws {
    guard isSafe(path) else { throw TrashProblem(t("Liegt nicht mehr vollständig in iCloud.")) }
    try remove(path)
}

/// Die Datei bleibt im Baum, belegt aber keinen Platz mehr.
func shrinkInTree(_ node: Node) {
    let size = node.size
    var current: Node? = node
    while let next = current { next.size -= size; current = next.parent }
}
