//claude
import Darwin
import Foundation

// Andere Benutzer scannen und aufräumen. Dafür startet sich das Programm selbst
// noch einmal kurz mit Admin-Rechten; das Passwort fragt macOS ab.

let usersFolder = "/Users"

/// Name des anderen Benutzers, dem der Pfad gehört, sonst nil.
func otherUser(of path: String, home: String?, users: String = usersFolder) -> String? {
    guard let rest = relative(path, to: users), let name = rest.split(separator: "/").first.map(String.init),
          name != "Shared", !name.hasPrefix(".") else { return nil }
    if let home, relative(path, to: home) != nil { return nil }
    return name
}

func otherUsers(home: String, users: String = usersFolder) -> [String] {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: users)) ?? []
    return names.sorted().filter { otherUser(of: users + "/" + $0, home: home, users: users) != nil && isRealFolder(users + "/" + $0) }
}

private func isRealFolder(_ path: String) -> Bool {
    var status = stat()
    return lstat(path, &status) == 0 && status.st_mode & S_IFMT == S_IFDIR
}

/// Für andere Benutzer gelten dieselben Sperren wie für den eigenen Ordner.
func otherProtection(_ path: String, user: String, users: String = usersFolder) -> String? {
    let home = users + "/" + user
    return path == home ? t("Ganze Benutzerordner sind geschützt.") : protectionReason(path, home: home)
}

// MARK: Scan übertragen

/// Eine Zeile je Eintrag, Eltern stehen immer vor ihren Kindern.
struct ScanRow: Codable {
    var n: String, p: Int, k: Int, s: Int64, i: UInt64, u: Double, c: Double, x: Bool
}

struct AdminScan: Codable {
    var rows: [ScanRow] = []
    var unreadable = 0
}

func adminScan(_ names: [String], users: String = usersFolder) throws -> AdminScan {
    var output = AdminScan()
    for name in names {
        guard !name.contains("/"), !name.hasPrefix("."), isRealFolder(users + "/" + name) else {
            throw TrashProblem(t("Kein Benutzerordner: %1", name))
        }
        let result = try scan(users + "/" + name)
        output.unreadable += result.unreadable
        var open: [(node: Node, parent: Int)] = [(result.root, -1)]
        while let (node, parent) = open.popLast() {
            let index = output.rows.count
            let kind = node.kind == .folder ? 0 : node.kind == .file ? 1 : 2
            output.rows.append(ScanRow(n: parent < 0 ? name : node.name, p: parent, k: kind, s: node.size,
                                       i: node.inode, u: node.lastUsed, c: node.lastChanged, x: node.unreadable))
            for child in node.children.reversed() { open.append((child, index)) }
        }
    }
    return output
}

/// Setzt die gescannten Benutzerordner in den Baum unter "Users" ein.
func graft(_ scan: AdminScan, into usersNode: Node) {
    var nodes: [Node] = []
    nodes.reserveCapacity(scan.rows.count)
    for row in scan.rows {
        let parent = nodes.indices.contains(row.p) ? nodes[row.p] : usersNode
        let node = Node(name: row.n, kind: [.folder, .file, .smallFiles][min(max(row.k, 0), 2)], parent: parent, size: row.s)
        node.inode = row.i
        node.lastUsed = row.u
        node.lastChanged = row.c
        node.unreadable = row.x
        nodes.append(node)
        if parent === usersNode {
            for old in usersNode.children where old.name == row.n { removeFromTree(old) }
            var above: Node? = usersNode
            while let current = above { current.size += row.s; above = current.parent }
        }
        parent.children.append(node)
    }
    usersNode.children.sort { $0.size > $1.size }
}

/// Gesperrte Ordner in einem Teilbaum.
func unreadableFolders(in node: Node) -> Int {
    var count = 0
    var open = [node]
    while let current = open.popLast() {
        if current.unreadable { count += 1 }
        open += current.children
    }
    return count
}

func findNode(_ path: String, in root: Node) -> Node? {
    guard let rest = relative(path, to: root.path) else { return nil }
    var node = root
    for part in rest.split(separator: "/") {
        guard let next = node.children.first(where: { $0.kind != .smallFiles && $0.name == part }) else { return nil }
        node = next
    }
    return node
}

// MARK: In den Papierkorb des anderen Benutzers

struct AdminItem: Codable {
    var path: String, inode: UInt64, isFolder: Bool
    var unlocked: Bool? = nil       // nach mehreren Warnungen freigeschaltet
}

/// Verschiebt einen Eintrag in den Papierkorb seines Besitzers. Jeder Ordner wird einzeln
/// und ohne Symlinks geöffnet, damit der Pfad nicht heimlich woanders hinführen kann.
func adminTrash(_ item: AdminItem, users: String = usersFolder, programs: [String]) throws {
    let parts = (relative(item.path, to: users) ?? "").components(separatedBy: "/")
    guard parts.count >= 2, !parts.contains(where: { ["", ".", ".."].contains($0) }),
          let user = otherUser(of: item.path, home: nil, users: users) else { throw TrashProblem(t("Dieser Ordner ist geschützt.")) }
    if let reason = otherProtection(item.path, user: user, users: users),
       item.unlocked != true || isHardLocked(item.path, home: users + "/" + user) { throw TrashProblem(reason) }
    if programs.contains(where: { $0 == item.path || $0.hasPrefix(item.path + "/") }) {
        throw TrashProblem(t("Läuft gerade. Erst beenden."))
    }

    func problem() -> TrashProblem {
        switch errno {
        case ENOENT: return TrashProblem(t("Nicht mehr vorhanden."))
        case ELOOP, ENOTDIR: return TrashProblem(t("Der Pfad führt inzwischen woanders hin."))
        case EPERM, EACCES: return TrashProblem(t("macOS verweigert den Zugriff. Gib SSD-Check Festplattenvollzugriff."))
        default: return TrashProblem(String(cString: strerror(errno)))
        }
    }
    let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
    let homeFolder = open(users + "/" + user, flags)
    guard homeFolder >= 0 else { throw problem() }
    defer { close(homeFolder) }
    var owner = stat()
    guard fstat(homeFolder, &owner) == 0 else { throw problem() }
    guard owner.st_uid >= 500 else { throw TrashProblem(t("Gehört zu macOS.")) }

    var parent = dup(homeFolder)
    guard parent >= 0 else { throw problem() }
    defer { close(parent) }
    for part in parts.dropFirst().dropLast() {
        let next = openat(parent, part, flags)
        guard next >= 0 else { throw problem() }
        close(parent)
        parent = next
    }
    let name = parts.last!
    var status = stat()
    guard fstatat(parent, name, &status, AT_SYMLINK_NOFOLLOW) == 0 else { throw problem() }
    let type = status.st_mode & S_IFMT
    guard type == (item.isFolder ? S_IFDIR : S_IFREG), UInt64(status.st_ino) == item.inode, status.st_dev == owner.st_dev else {
        throw TrashProblem(t("Hat sich seit dem Scan verändert."))
    }

    if mkdirat(homeFolder, ".Trash", 0o700) == 0 {
        fchownat(homeFolder, ".Trash", owner.st_uid, owner.st_gid, AT_SYMLINK_NOFOLLOW)
    }
    let trash = openat(homeFolder, ".Trash", flags)
    guard trash >= 0 else { throw problem() }
    defer { close(trash) }
    var trashStatus = stat()
    guard fstat(trash, &trashStatus) == 0 else { throw problem() }
    guard trashStatus.st_uid == owner.st_uid else { throw TrashProblem(t("Der Papierkorb gehört jemand anderem.")) }

    let base = (name as NSString).deletingPathExtension, ending = (name as NSString).pathExtension
    for number in 1...999 {
        let target = number == 1 ? name : "\(base) \(number)" + (ending.isEmpty ? "" : "." + ending)
        // RENAME_EXCL: im Papierkorb wird nie etwas überschrieben.
        if renameatx_np(parent, name, trash, target, UInt32(RENAME_EXCL)) == 0 { return }
        if errno != EEXIST { throw problem() }
    }
    throw TrashProblem(t("Im Papierkorb gibt es schon zu viele Einträge mit diesem Namen."))
}

/// Antwort je Eintrag: leer bei Erfolg, sonst der Grund.
func adminTrashAll(_ items: [AdminItem], users: String = usersFolder) throws -> [String] {
    let programs = try runningPrograms()
    return items.map { item in
        do { try adminTrash(item, users: users, programs: programs); return "" } catch { return error.localizedDescription }
    }
}

// MARK: Mit Admin-Rechten starten

struct AdminCancelled: Error {}

/// Startet ein Programm über das Passwortfenster von macOS und liefert dessen Ausgabe.
func runAsAdmin(_ command: [String], prompt: String, admin: Bool = true) throws -> Data {
    let script = """
    on run argv
        set commandLine to ""
        repeat with argument in rest of argv
            set commandLine to commandLine & quoted form of (argument as text) & " "
        end repeat
        do shell script commandLine \(admin ? "with prompt (item 1 of argv) with administrator privileges " : "")without altering line endings
    end run
    """
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    process.arguments = ["-e", script, prompt] + command
    let output = Pipe(), errors = Pipe()
    process.standardOutput = output
    process.standardError = errors
    try process.run()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        if message.contains("(-128)") { throw AdminCancelled() }
        throw TrashProblem(message.trimmingCharacters(in: .whitespacesAndNewlines))
    }
    return data
}

/// Teil, der mit Admin-Rechten läuft. Gibt nil zurück, wenn kein Admin-Aufruf vorliegt.
func adminCommand(_ arguments: [String]) throws -> Data? {
    guard arguments.count >= 3 else { return nil }
    switch arguments[1] {
    case "--admin-scan": return try JSONEncoder().encode(adminScan(Array(arguments[2...])))
    case "--admin-trash", "--admin-empty-trash":
        // Als Admin kennt macOS die Sprache des Benutzers nicht, deshalb kommt sie mit.
        if arguments.count > 3 { Language.load(arguments[3], from: Bundle.main.resourcePath ?? "") }
        // Base64, weil macOS Umlaute in Argumenten sonst umschreibt.
        guard let list = Data(base64Encoded: arguments[2]) else { throw TrashProblem(t("Unlesbare Liste.")) }
        let items = try JSONDecoder().decode([AdminItem].self, from: list)
        return try JSONEncoder().encode(arguments[1] == "--admin-trash" ? adminTrashAll(items) : adminEmptyTrashAll(items))
    default: return nil
    }
}
