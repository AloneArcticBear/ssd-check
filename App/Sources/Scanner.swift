//claude
import Darwin
import Foundation

let MB: Int64 = 1024 * 1024
let dataVolume = "/System/Volumes/Data"

/// Ein Eintrag im Baum.
final class Node: Identifiable {
    enum Kind { case folder, file, smallFiles }

    let name: String
    let kind: Kind
    weak var parent: Node?
    var size: Int64
    var inode: UInt64 = 0
    var lastUsed: Double = 0            // nur bei Dateien
    var lastChanged: Double = 0         // nur bei Dateien
    var children: [Node] = []
    var markers: Set<String> = []       // Projektdateien wie package.json
    var unreadable = false
    var smallCount = 0
    var smallSize: Int64 = 0

    init(name: String, kind: Kind, parent: Node?, size: Int64 = 0) {
        self.name = name
        self.kind = kind
        self.parent = parent
        self.size = size
    }

    /// Name zum Anzeigen. Der Sammeleintrag beginnt mit der Anzahl seiner Dateien.
    var label: String {
        guard kind == .smallFiles, let count = Int(name.prefix { $0.isNumber }) else { return name }
        return count == 1 ? t("1 kleine Datei") : t("%1 kleine Dateien", count)
    }

    /// Voller Pfad, beim Scan des ganzen Macs ohne das Präfix des Daten-Volumes.
    var path: String {
        var parts: [String] = []
        var node: Node? = self
        while let current = node {
            parts.append(current.name)
            node = current.parent
        }
        var path = parts.removeLast()
        for part in parts.reversed() {
            path += path.hasSuffix("/") ? part : "/" + part
        }
        return visiblePath(path)
    }
}

func visiblePath(_ path: String) -> String {
    if path == dataVolume { return "/" }
    return path.hasPrefix(dataVolume + "/") ? String(path.dropFirst(dataVolume.count)) : path
}

/// Pfad relativ zu base: "" bei Gleichheit, nil wenn er nicht darin liegt.
func relative(_ path: String, to base: String) -> String? {
    if path == base { return "" }
    let prefix = base.hasSuffix("/") ? base : base + "/"
    return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : nil
}

func resolved(_ path: String) -> String? {
    guard let real = realpath(path, nil) else { return nil }
    defer { free(real) }
    return String(cString: real)
}

/// Sichtbare Laufwerke außer der eingebauten SSD.
func externalDrives() -> [String] {
    (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: .skipHiddenVolumes) ?? [])
        .map(\.path).filter { $0.hasPrefix("/Volumes/") }.sorted()
}

struct ScanResult {
    let root: Node
    var files = 0
    var unreadable = 0
}

enum ScanError: LocalizedError {
    case notFound(String), cancelled

    var errorDescription: String? {
        switch self {
        case .notFound(let path): return t("Ordner nicht lesbar: %1", path)
        case .cancelled: return t("Scan abgebrochen.")
        }
    }
}

/// Liest einen Ordner ein: zählt belegte Blöcke, folgt keinen Symlinks, bleibt auf
/// demselben Volume, zählt Hardlinks einmal und öffnet keine reinen Cloud-Ordner.
func scan(_ start: String, isCancelled: () -> Bool = { false },
          progress: (Int, String) -> Void = { _, _ in }) throws -> ScanResult {
    guard var startPath = resolved(start) else { throw ScanError.notFound(start) }
    if startPath == "/" { startPath = dataVolume }

    let smallFile: Int64 = 64 * 1024    // kleinere Dateien je Ordner zusammenfassen
    let cloudOnly: UInt32 = 0x4000_0000 // SF_DATALESS
    let markerNames: Set<String> = ["package.json", "Cargo.toml", "pyvenv.cfg"]
    let nameOffset = MemoryLayout<FTSENT>.offset(of: \FTSENT.fts_name)!

    var arguments: [UnsafeMutablePointer<CChar>?] = [strdup(startPath), nil]
    defer { free(arguments[0]) }
    guard let stream = fts_open(&arguments, FTS_PHYSICAL | FTS_XDEV | FTS_NOCHDIR, nil) else {
        throw ScanError.notFound(start)
    }
    defer { fts_close(stream) }

    var result = ScanResult(root: Node(name: startPath, kind: .folder, parent: nil))
    var folders: [Node] = []
    var seenLinks = Set<UInt64>()
    var lastProgress = 0.0
    var counter = 0

    while let entry = fts_read(stream) {
        counter += 1
        if counter % 512 == 0 {
            if isCancelled() { throw ScanError.cancelled }
            let now = ProcessInfo.processInfo.systemUptime
            if now - lastProgress > 0.15 {
                lastProgress = now
                progress(result.files, visiblePath(String(cString: entry.pointee.fts_path)))
            }
        }

        let info = Int32(entry.pointee.fts_info)
        switch info {
        case FTS_D:
            let status = entry.pointee.fts_statp.pointee
            let node: Node
            if let parent = folders.last {
                let name = String(cString: UnsafeRawPointer(entry).advanced(by: nameOffset)
                    .assumingMemoryBound(to: CChar.self))
                node = Node(name: name, kind: .folder, parent: parent)
                parent.children.append(node)
            } else {
                node = result.root
            }
            node.size = Int64(status.st_blocks) * 512
            node.inode = UInt64(status.st_ino)
            folders.append(node)
            if status.st_flags & cloudOnly != 0 { fts_set(stream, entry, FTS_SKIP) }

        case FTS_DP:
            guard let node = folders.popLast() else { break }
            if node.smallCount > 0 {
                node.children.append(Node(name: node.smallCount == 1 ? "1 kleine Datei" : "\(node.smallCount) kleine Dateien", kind: .smallFiles,
                                          parent: node, size: node.smallSize))
            }
            node.children.sort { $0.size > $1.size }
            node.size += node.children.reduce(0) { $0 + $1.size }

        case FTS_DNR:
            // Kommt nach FTS_D anstelle von FTS_DP.
            result.unreadable += 1
            folders.popLast()?.unreadable = true

        case FTS_ERR, FTS_NS:
            result.unreadable += 1

        case FTS_DC, FTS_DOT:
            break

        default:
            guard let parent = folders.last else { break }
            let status = entry.pointee.fts_statp.pointee
            result.files += 1
            if status.st_nlink > 1, !seenLinks.insert(UInt64(status.st_ino)).inserted { break }
            let name = String(cString: UnsafeRawPointer(entry).advanced(by: nameOffset)
                .assumingMemoryBound(to: CChar.self))
            if markerNames.contains(name) { parent.markers.insert(name) }
            let size = Int64(status.st_blocks) * 512
            if size < smallFile {
                parent.smallCount += 1
                parent.smallSize += size
            } else {
                let node = Node(name: name, kind: .file, parent: parent, size: size)
                node.inode = UInt64(status.st_ino)
                node.lastUsed = Double(max(status.st_mtimespec.tv_sec, status.st_atimespec.tv_sec,
                                           status.st_birthtimespec.tv_sec))
                node.lastChanged = Double(status.st_mtimespec.tv_sec)
                parent.children.append(node)
            }
        }
    }
    return result
}

/// Ersetzt den Sammeleintrag "144 kleine Dateien" durch die einzelnen Dateien.
func expandSmallFiles(_ group: Node) {
    guard group.kind == .smallFiles, let folder = group.parent,
          let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return }
    let known = Set(folder.children.map(\.name))
    var files: [Node] = []
    for name in names where !known.contains(name) {
        var status = stat()
        guard lstat(folder.path + "/" + name, &status) == 0, status.st_mode & S_IFMT == S_IFREG else { continue }
        let node = Node(name: name, kind: .file, parent: folder, size: Int64(status.st_blocks) * 512)
        node.inode = UInt64(status.st_ino)
        node.lastChanged = Double(status.st_mtimespec.tv_sec)
        files.append(node)
    }
    folder.children.removeAll { $0 === group }
    folder.children += files
    folder.children.sort { $0.size > $1.size }
}
