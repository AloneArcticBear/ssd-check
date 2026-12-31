//claude
import CryptoKit
import Darwin
import Foundation

/// Eine von mehreren gleichen Dateien. Pakete wie Apps zählen als eine Datei.
struct Copy {
    let index: Int          // Stelle in der Liste der Kandidaten
    let modified: Double
    let clone: UInt64?      // gleiche Nummer: Die Kopien teilen sich den Platz auf der SSD
}

private let packageTypes = [".app", ".bundle", ".framework", ".plugin", ".pages", ".numbers", ".key", ".rtfd", ".xcodeproj", ".playground"]
private let skippedTypes = [".photoslibrary", ".musiclibrary", ".tvlibrary", ".fcpbundle", ".logicx", ".band", ".imovielibrary",
                            ".sparsebundle", ".git", ".lrdata", ".download"]

/// Eigene Dateien ab minSize. Library, versteckte Ordner, macOS, andere Benutzer und Paketordner von
/// Programmiersprachen bleiben außen vor: Dort sind Kopien normal und Löschen macht etwas kaputt.
func duplicateCandidates(_ root: Node, home: String, minSize: Int64 = MB, exceptions: Exceptions = Exceptions()) -> [Node] {
    var found: [Node] = []
    var stack = [(root, root.path)]
    while let (node, path) = stack.popLast() {
        if node.size < minSize || node.kind == .smallFiles || node.unreadable { continue }
        let inHome = relative(path, to: home)
        let parts = (inHome ?? path).split(separator: "/").map(String.init)
        if inHome == nil, let top = parts.first, Rules.systemFolders.contains(top) { continue }
        if inHome != nil, parts.first == "Library" { continue }
        if node.parent != nil, node.name.hasPrefix(".") || node.name == "node_modules" || node.markers.contains("pyvenv.cfg") { continue }
        if otherUser(of: path, home: home) != nil { continue }
        let name = node.name.lowercased()
        if skippedTypes.contains(where: name.hasSuffix) { continue }
        if node.kind == .file || packageTypes.contains(where: name.hasSuffix) {
            if !exceptions.covers(path) { found.append(node) }
            continue
        }
        for child in node.children { stack.append((child, path.hasSuffix("/") ? path + child.name : path + "/" + child.name)) }
    }
    return found
}

private let notLocal: UInt32 = 0x4000_0000    // SF_DATALESS: liegt nur in der Cloud, Lesen würde es laden

private func info(_ path: String) -> stat? {
    var status = stat()
    return lstat(path, &status) == 0 && status.st_flags & notLocal == 0 ? status : nil
}

/// Klone (Kopien im Finder auf derselben SSD) haben dieselbe Nummer.
func cloneNumber(_ path: String) -> UInt64? {
    var request = attrlist()
    request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
    request.forkattr = 0x100                    // ATTR_CMNEXT_CLONEID
    var answer = [UInt8](repeating: 0, count: 12)
    guard getattrlist(path, &request, &answer, answer.count, 0x21) == 0 else { return nil }    // ohne Links, erweitert
    let number = answer.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: UInt64.self) }
    return number == 0 ? nil : number
}

/// Sucht gleiche Dateien: erst gleiche Größe, dann Anfang und Ende, zuletzt der ganze Inhalt.
func findDuplicates(_ paths: [String], isCancelled: () -> Bool = { false }, progress: (Int64, Int64) -> Void = { _, _ in }) -> [[Copy]] {
    struct Item { let index: Int, size: Int64, modified: Double, parts: [String]?, biggest: String }
    var bySize: [String: [Item]] = [:]
    var seen = Set<UInt64>()
    for (index, path) in paths.enumerated() {
        if isCancelled() { return [] }
        guard let status = info(path), seen.insert(UInt64(status.st_ino)).inserted else { continue }
        let modified = Double(status.st_mtimespec.tv_sec)
        if status.st_mode & S_IFMT == S_IFREG {
            guard status.st_nlink == 1 else { continue }
            bySize["\(status.st_size)", default: []].append(Item(index: index, size: Int64(status.st_size), modified: modified, parts: nil, biggest: path))
        } else if status.st_mode & S_IFMT == S_IFDIR, let parts = try? FileManager.default.subpathsOfDirectory(atPath: path).sorted() {
            var size: Int64 = 0, biggest = (path: "", size: Int64(-1)), complete = true
            for part in parts {
                guard let inner = info(path + "/" + part) else { complete = false; break }
                guard inner.st_mode & S_IFMT == S_IFREG else { continue }
                size += Int64(inner.st_size)
                if Int64(inner.st_size) > biggest.size { biggest = (path + "/" + part, Int64(inner.st_size)) }
            }
            guard complete, biggest.size > 0 else { continue }
            bySize["\(size) \(parts.count)", default: []].append(Item(index: index, size: size, modified: modified, parts: parts, biggest: biggest.path))
        }
    }

    /// Prüfsumme der Datei, mit edges nur von Anfang und Ende.
    func digest(_ path: String, into hash: inout SHA256, edges: Bool = false) -> Bool {
        let file = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard file >= 0 else { return false }
        defer { close(file) }
        _ = fcntl(file, F_NOCACHE, 1)
        var buffer = [UInt8](repeating: 0, count: edges ? 65536 : 1 << 20)
        func take(_ count: Int) { buffer.withUnsafeBytes { hash.update(bufferPointer: UnsafeRawBufferPointer(rebasing: $0[0..<count])) } }
        if edges {
            var count = pread(file, &buffer, buffer.count, 0)
            guard count >= 0 else { return false }
            take(count)
            count = pread(file, &buffer, buffer.count, max(0, lseek(file, 0, SEEK_END) - off_t(buffer.count)))
            guard count >= 0 else { return false }
            take(count)
            return true
        }
        while true {
            if isCancelled() { return false }
            let count = read(file, &buffer, buffer.count)
            if count < 0 { return false }
            if count == 0 { return true }
            take(count)
            done += Int64(count)
            progress(done, total)
        }
    }
    func split(_ group: [Item], _ key: (Item) -> String?) -> [[Item]] {
        var parts: [String: [Item]] = [:]
        for item in group { if let value = key(item) { parts[value, default: []].append(item) } }
        return parts.values.filter { $0.count > 1 }
    }
    func text(_ hash: SHA256) -> String { hash.finalize().map { String(format: "%02x", $0) }.joined() }

    var done: Int64 = 0, total: Int64 = 0
    let likely = bySize.values.filter { $0.count > 1 }.flatMap { group in
        group[0].parts != nil ? [group] : split(group) { item in
            var hash = SHA256()
            return digest(paths[item.index], into: &hash, edges: true) ? text(hash) : nil
        }
    }
    total = likely.joined().reduce(0) { $0 + $1.size }
    var result: [[Copy]] = []
    for group in likely {
        if isCancelled() { return [] }
        result += split(group) { item in
            var hash = SHA256()
            let path = paths[item.index]
            guard let parts = item.parts else { return digest(path, into: &hash) ? text(hash) : nil }
            for part in parts {
                guard let status = info(path + "/" + part) else { return nil }
                hash.update(data: Data("\(part)\0\(status.st_mode & S_IFMT) \(status.st_size)\0".utf8))
                switch status.st_mode & S_IFMT {
                case S_IFREG: if !digest(path + "/" + part, into: &hash) { return nil }
                case S_IFLNK: hash.update(data: Data(((try? FileManager.default.destinationOfSymbolicLink(atPath: path + "/" + part)) ?? "?").utf8))
                default: break
                }
            }
            return text(hash)
        }.map { $0.map { Copy(index: $0.index, modified: $0.modified, clone: cloneNumber($0.biggest)) } }
    }
    return isCancelled() ? [] : result
}

/// So viele Kopien belegen wirklich eigenen Platz.
func separateCopies(_ copies: [Copy]) -> Int {
    Set(copies.compactMap(\.clone)).count + copies.filter { $0.clone == nil }.count
}
