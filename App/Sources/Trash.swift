//claude
import Darwin
import Foundation

struct TrashProblem: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

/// Volle Pfade aller laufenden Programme.
func runningPrograms() throws -> [String] {
    var pids = [pid_t](repeating: 0, count: 20000)
    let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
    guard count > 0 else { throw TrashProblem(t("Laufende Programme konnten nicht geprüft werden.")) }
    var buffer = [CChar](repeating: 0, count: 4096)
    return pids.prefix(Int(count)).compactMap { pid in
        proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : nil
    }
}

/// Grund, warum ein Vorschlag nicht verschoben werden darf, sonst nil.
func reasonNotToMove(_ item: Suggestion, home: String, programs: [String], unlocked: Bool = false) -> String? {
    let path = item.path
    if item.category == .trash { return t("Der Papierkorb wird im Finder geleert.") }
    if relative(home, to: path) != nil || path.filter({ $0 == "/" }).count < 2 {
        return t("Dieser Ordner ist geschützt.")
    }
    if item.category == .own, let reason = protectionReason(path, home: home), !unlocked || isHardLocked(path, home: home) { return reason }
    var status = stat()
    guard lstat(path, &status) == 0 else { return t("Nicht mehr vorhanden.") }
    guard resolved(path) == path else { return t("Der Pfad führt inzwischen woanders hin.") }
    let isFolder = status.st_mode & S_IFMT == S_IFDIR
    guard isFolder == (item.node.kind == .folder) else { return t("Hat sich seit dem Scan verändert.") }
    if programs.contains(where: { $0.hasPrefix(path + "/") }) { return t("Läuft gerade. Erst beenden.") }
    return nil
}

func systemTrash(_ path: String) throws {
    try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil)
}

/// Fehlen nur die Rechte? Dann hilft der Finder weiter, denn er fragt nach dem Admin-Passwort.
func isPermissionProblem(_ error: Error) -> Bool {
    let error = error as NSError
    if error.domain == NSCocoaErrorDomain, [NSFileWriteNoPermissionError, NSFileReadNoPermissionError].contains(error.code) { return true }
    if error.domain == NSPOSIXErrorDomain, [Int(EPERM), Int(EACCES)].contains(error.code) { return true }
    return (error.userInfo[NSUnderlyingErrorKey] as? Error).map(isPermissionProblem) ?? false
}

/// Legt einen Vorschlag in den Papierkorb und prüft vorher noch einmal alles.
func moveToTrash(_ item: Suggestion, home: String, unlocked: Bool = false, using trash: (String) throws -> Void = systemTrash) throws {
    if let reason = reasonNotToMove(item, home: home, programs: try runningPrograms(), unlocked: unlocked) {
        throw TrashProblem(reason)
    }
    try trash(item.path)
}

/// Verschobenen Eintrag auch aus dem Scan-Ergebnis nehmen.
func removeFromTree(_ node: Node) {
    var parent = node.parent
    parent?.children.removeAll { $0 === node }
    while let current = parent {
        current.size -= node.size
        parent = current.parent
    }
}
