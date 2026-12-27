//claude
import Darwin
import Foundation

// Einträge im Papierkorb eines anderen Benutzers endgültig löschen. Läuft mit Admin-Rechten,
// deshalb zählt nur, was die geöffneten Ordner selbst sagen, nie ein Pfad.

/// Zerlegt users/<Benutzer>/.Trash/<Name>, alles andere ergibt nil. Getrennt wird nach Bytes,
/// weil Swift einen Schrägstrich vor einem Akzentzeichen sonst nicht als solchen erkennt.
private func trashEntry(_ path: String, home: String?, users: String) -> (user: String, name: String)? {
    let prefix = Array((users + "/").utf8), bytes = Array(path.utf8)
    guard bytes.starts(with: prefix), !bytes.contains(0) else { return nil }
    let parts = bytes.dropFirst(prefix.count).split(separator: UInt8(ascii: "/"), omittingEmptySubsequences: false)
        .map { String(decoding: $0, as: UTF8.self) }
    guard parts.count == 3, parts[1] == ".Trash", !["", ".", ".."].contains(parts[2]),
          otherUser(of: users + "/" + parts[0], home: home, users: users) == parts[0] else { return nil }
    return (parts[0], parts[2])
}

/// Nur direkte Einträge im Papierkorb eines anderen Benutzers.
func isInOtherTrash(_ path: String, home: String?, users: String = usersFolder) -> Bool {
    trashEntry(path, home: home, users: users) != nil
}

private let folderFlags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC

private func problem() -> TrashProblem {
    switch errno {
    case ENOENT: return TrashProblem(t("Nicht mehr vorhanden."))
    case ELOOP, ENOTDIR: return TrashProblem(t("Der Pfad führt inzwischen woanders hin."))
    case EPERM, EACCES: return TrashProblem(t("macOS verweigert den Zugriff. Gib SSD-Check Festplattenvollzugriff."))
    default: return TrashProblem(String(cString: strerror(errno)))
    }
}

private func isFolder(_ status: stat) -> Bool { status.st_mode & S_IFMT == S_IFDIR }

private func status(of folder: Int32) throws -> stat {
    var status = stat()
    guard fstat(folder, &status) == 0 else { throw problem() }
    return status
}

/// Öffnet einen Ordner in parent, ohne Symlinks zu folgen.
private func openFolder(_ name: String, in parent: Int32) throws -> Int32 {
    let folder = openat(parent, name, folderFlags)
    guard folder >= 0 else { throw problem() }
    return folder
}

/// Die ersten Namen im Ordner. Wird immer neu geöffnet, damit Löschen das Lesen nicht stört.
private func someNames(in folder: Int32) throws -> [String] {
    let copy = try openFolder(".", in: folder)
    guard let stream = fdopendir(copy) else { let error = problem(); close(copy); throw error }
    defer { closedir(stream) }
    var names: [String] = []
    while names.count < 500 {
        errno = 0
        guard let entry = readdir(stream) else {
            if errno != 0 { throw problem() }
            break
        }
        let name = withUnsafePointer(to: &entry.pointee.d_name) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) { String(cString: $0) }
        }
        if name != ".", name != ".." { names.append(name) }
    }
    return names
}

/// Löscht einen Eintrag im Papierkorb endgültig. Offen ist immer nur der aktuelle Ordner,
/// zurück geht es über "..", und jeder Ordner muss dabei derselbe geblieben sein.
func adminEmptyTrash(_ item: AdminItem, users: String = usersFolder, programs: [String]) throws {
    guard let (user, name) = trashEntry(item.path, home: nil, users: users) else {
        throw TrashProblem(t("Dieser Ordner ist geschützt."))
    }
    // Ohne Groß- und Kleinschreibung, denn das Dateisystem unterscheidet sie meist auch nicht.
    let path = item.path.lowercased()
    if programs.contains(where: { $0.lowercased() == path || $0.lowercased().hasPrefix(path + "/") }) {
        throw TrashProblem(t("Läuft gerade. Erst beenden."))
    }

    let usersFolder = open(users, folderFlags)
    guard usersFolder >= 0 else { throw problem() }
    defer { close(usersFolder) }
    let homeFolder = try openFolder(user, in: usersFolder)
    defer { close(homeFolder) }
    let owner = try status(of: homeFolder)
    guard owner.st_uid >= 500 else { throw TrashProblem(t("Gehört zu macOS.")) }

    var current = try openFolder(".Trash", in: homeFolder)
    defer { close(current) }
    let trash = try status(of: current)
    guard trash.st_uid == owner.st_uid else { throw TrashProblem(t("Der Papierkorb gehört jemand anderem.")) }
    guard trash.st_dev == owner.st_dev else { throw TrashProblem(t("Darin liegt ein anderes Volume.")) }

    var deleted = false
    /// Offene Ebenen: Name und Inode des Ordners und was darin noch zu tun ist.
    var levels: [(name: String, inode: ino_t, names: [String])] = [("", trash.st_ino, [])]

    func same(_ folder: Int32, _ inode: ino_t) throws {
        let now = try status(of: folder)
        guard now.st_ino == inode, now.st_dev == owner.st_dev else { throw TrashProblem(t("Der Pfad führt inzwischen woanders hin.")) }
    }
    func check(_ name: String) throws -> stat {
        var status = stat()
        guard fstatat(current, name, &status, AT_SYMLINK_NOFOLLOW) == 0 else { throw problem() }
        return status
    }
    /// Löscht eine Datei oder einen Link sofort. Ein Ordner wird geöffnet und zur aktuellen Ebene.
    func remove(_ name: String, _ status: stat) throws {
        guard status.st_dev == owner.st_dev else { throw TrashProblem(t("Darin liegt ein anderes Volume.")) }
        let locks = UInt32(UF_IMMUTABLE) | UInt32(UF_APPEND) | UInt32(SF_IMMUTABLE) | UInt32(SF_APPEND)
        guard status.st_flags & locks == 0 else { throw TrashProblem(t("„%1“ ist gesperrt.", name)) }
        guard isFolder(status) else {
            guard unlinkat(current, name, 0) == 0 else { throw problem() }
            deleted = true
            return
        }
        let next = try openFolder(name, in: current)
        do { try same(next, status.st_ino) } catch { close(next); throw error }
        close(current)
        current = next
        levels.append((name, status.st_ino, []))
    }

    let first = try check(name)
    guard isFolder(first) == item.isFolder, UInt64(first.st_ino) == item.inode, first.st_dev == owner.st_dev else {
        throw TrashProblem(t("Hat sich seit dem Scan verändert."))
    }
    do {
        try remove(name, first)
        while levels.count > 1 {
            if levels[levels.count - 1].names.isEmpty { levels[levels.count - 1].names = try someNames(in: current) }
            if let next = levels[levels.count - 1].names.popLast() {
                try remove(next, check(next))
                continue
            }
            // Leer: eine Ebene zurück und den Ordner selbst entfernen.
            let parent = try openFolder("..", in: current)
            do { try same(parent, levels[levels.count - 2].inode) } catch { close(parent); throw error }
            close(current)
            current = parent
            let done = levels.removeLast()
            guard try check(done.name).st_ino == done.inode else { throw TrashProblem(t("Der Pfad führt inzwischen woanders hin.")) }
            guard unlinkat(current, done.name, AT_REMOVEDIR) == 0 else { throw problem() }
            deleted = true
        }
    } catch {
        guard deleted else { throw error }
        throw TrashProblem(t("%1 Ein Teil ist schon endgültig gelöscht.", error.localizedDescription))
    }
}

/// Antwort je Eintrag: leer bei Erfolg, sonst der Grund.
func adminEmptyTrashAll(_ items: [AdminItem], users: String = usersFolder) throws -> [String] {
    let programs = try runningPrograms()
    return items.map { item in
        do { try adminEmptyTrash(item, users: users, programs: programs); return "" } catch { return error.localizedDescription }
    }
}
