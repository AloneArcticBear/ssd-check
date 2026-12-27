//claude
import CoreServices
import Darwin
import Foundation

// Beobachtet, welche Programme wie viel schreiben und in welche Dateien.
// Die Menge je Programm zählt macOS selbst. Die Dateien kommen aus den zum Schreiben
// geöffneten Dateien jedes Programms und aus den Änderungsmeldungen des Dateisystems.
// Ohne Admin-Rechte sind nur die Programme des angemeldeten Benutzers sichtbar.

struct WrittenFile: Identifiable {
    var id: String { path }
    let path: String
    let grown: Int64        // Zuwachs seit Beginn, 0 = geändert ohne messbaren Zuwachs
    let guessed: Bool       // Programm nur am Ordnernamen erkannt
    let gone: Bool          // inzwischen wieder gelöscht
}

struct WritingProgram: Identifiable {
    var id: String { path }
    let path: String        // App oder Programmdatei, leer = nicht zugeordnet
    let name: String
    let written: Int64
    let perSecond: Int64
    let files: [WrittenFile]
}

/// Äußerste App, in der ein Programm steckt, sonst das Programm selbst.
func programPath(_ executable: String) -> String {
    var path = ""
    for part in executable.split(separator: "/") {
        path += "/" + part
        if part.lowercased().hasSuffix(".app") { return path }
    }
    return path
}

/// Alle Methoden laufen auf der eigenen Warteschlange.
final class WriteWatcher: @unchecked Sendable {
    private struct FileKey: Hashable { let device: Int32, inode: UInt64 }
    private struct Running { let started: UInt64; let program: String; var written: UInt64 }
    private struct Program { var written: Int64 = 0; var recent: [(time: Double, bytes: Int64)] = []; var names: Set<String> = [] }
    private struct File { var base: Int64; var size: Int64; var program: String; var guessed: Bool; var gone = false }

    private let queue = DispatchQueue(label: "ssd-check.beobachten", qos: .utility)
    private let home: String
    private var timer: DispatchSourceTimer?
    private var stream: FSEventStreamRef?
    private var begin = 0.0
    private var lastPoll = 0.0
    private var running: [pid_t: Running] = [:]
    private var programs: [String: Program] = [:]
    private var writers: [FileKey: String] = [:]    // wer eine Datei zum Schreiben offen hatte
    private var baseSizes: [FileKey: Int64] = [:]
    private var files: [String: File] = [:]
    private let maxFiles = 50_000

    init(home: String) { self.home = home }

    /// Beginnt neu. `report` wird jede Sekunde auf der eigenen Warteschlange aufgerufen.
    func start(folder: String = "/", report: @escaping ([WritingProgram]) -> Void) {
        queue.sync {
            stopNow()
            running = [:]; programs = [:]; writers = [:]; baseSizes = [:]; files = [:]
            begin = Date().timeIntervalSince1970
            poll(first: true)
            startEvents(folder)
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(100))
            timer.setEventHandler { [weak self] in
                guard let self else { return }
                self.poll()
                report(self.result())
            }
            timer.resume()
            self.timer = timer
        }
    }

    func stop() { queue.sync { stopNow() } }

    private func stopNow() {
        timer?.cancel()
        timer = nil
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
        stream = nil
    }

    // MARK: Programme

    private func poll(first: Bool = false) {
        let now = Date().timeIntervalSince1970
        lastPoll = now
        var pids = [pid_t](repeating: 0, count: 20_000)
        let count = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        var alive: [pid_t: Running] = [:]
        var pathBuffer = [CChar](repeating: 0, count: 4096)
        for pid in pids.prefix(max(count, 0)) where pid > 0 {
            var usage = rusage_info_v4()
            let status = withUnsafeMutablePointer(to: &usage) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
            }
            guard status == 0 else { continue }     // gehört macOS oder einem anderen Benutzer
            var entry: Running
            if let known = running[pid], known.started == usage.ri_proc_start_abstime {
                entry = known
            } else {
                guard proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count)) > 0 else { continue }
                entry = Running(started: usage.ri_proc_start_abstime, program: programPath(String(cString: pathBuffer)),
                                written: first ? usage.ri_diskio_byteswritten : 0)
            }
            if usage.ri_diskio_byteswritten > entry.written {
                let bytes = Int64(usage.ri_diskio_byteswritten - entry.written)
                programs[entry.program, default: newProgram(entry.program)].written += bytes
                programs[entry.program]!.recent.append((now, bytes))
                entry.written = usage.ri_diskio_byteswritten
            }
            alive[pid] = entry
            readOpenFiles(pid, entry.program, first: first)
        }
        running = alive
        for key in programs.keys { programs[key]!.recent.removeAll { $0.time < now - 5 } }
    }

    private func newProgram(_ path: String) -> Program {
        var program = Program()
        program.names = [displayName(path).lowercased()]
        if path.hasSuffix(".app"), let id = Bundle(path: path)?.bundleIdentifier { program.names.insert(id.lowercased()) }
        return program
    }

    private func readOpenFiles(_ pid: pid_t, _ program: String, first: Bool) {
        let entrySize = MemoryLayout<proc_fdinfo>.stride
        let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard needed > 0 else { return }
        var list = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed) / entrySize + 16)
        let bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &list, Int32(list.count * entrySize))
        guard bytes > 0 else { return }
        for entry in list.prefix(Int(bytes) / entrySize) where entry.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
            var info = vnode_fdinfowithpath()
            let size = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
            guard proc_pidfdinfo(pid, entry.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, size) == size,
                  info.pfi.fi_openflags & UInt32(FWRITE) != 0 else { continue }
            let status = info.pvip.vip_vi.vi_stat
            guard status.vst_mode & S_IFMT == S_IFREG else { continue }
            let key = FileKey(device: Int32(bitPattern: status.vst_dev), inode: status.vst_ino)
            let used = Int64(status.vst_blocks) * 512
            writers[key] = program
            if first { baseSizes[key] = used }
            guard !first, Double(status.vst_mtime) >= begin.rounded(.down) else {
                if baseSizes[key] == nil { baseSizes[key] = used }
                continue
            }
            let path = withUnsafeBytes(of: &info.pvip.vip_path) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
            if !path.isEmpty { note(visiblePath(path), key, used, born: Double(status.vst_birthtime)) }
        }
    }

    // MARK: Dateien

    private func note(_ path: String, _ key: FileKey, _ size: Int64, born: Double) {
        var file: File
        if let known = files[path] {
            file = known
        } else {
            guard files.count < maxFiles else { return }
            // Vor Beginn schon da und noch nie gesehen: Zuwachs erst ab jetzt messbar.
            let base = born >= begin.rounded(.down) ? 0 : baseSizes[key] ?? size
            file = File(base: base, size: size, program: "", guessed: false)
        }
        file.size = size
        file.gone = false
        if let writer = writers[key] {
            file.program = writer
            file.guessed = false
        } else if file.program.isEmpty, let program = guess(path) {
            file.program = program
            file.guessed = true
        }
        files[path] = file
    }

    /// Ordner wie "Library/Caches/com.firma.app" verraten, zu welchem Programm sie gehören.
    private func guess(_ path: String) -> String? {
        guard let parts = relative(path, to: home)?.split(separator: "/"), parts.count > 3, parts[0] == "Library" else { return nil }
        let folder = parts[2].lowercased()
        return programs.first { $0.value.names.contains(folder) }?.key
    }

    private func startEvents(_ folder: String) {
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, paths, _, _ in
            let list = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
            Unmanaged<WriteWatcher>.fromOpaque(info!).takeUnretainedValue().changed(list)
        }
        let flags = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer
        guard let stream = FSEventStreamCreate(nil, callback, &context, [folder] as CFArray,
                                               FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3, UInt32(flags)) else { return }
        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
        self.stream = stream
    }

    private func changed(_ paths: [String]) {
        // Schnell nachsehen, wer die Datei gerade offen hat.
        if Date().timeIntervalSince1970 - lastPoll > 0.3 { poll() }
        for raw in Set(paths) {
            let path = visiblePath(raw)
            var status = stat()
            guard lstat(path, &status) == 0 else {
                files[path]?.gone = true
                continue
            }
            guard status.st_mode & S_IFMT == S_IFREG, Double(status.st_mtimespec.tv_sec) >= begin.rounded(.down) else { continue }
            note(path, FileKey(device: status.st_dev, inode: UInt64(status.st_ino)), Int64(status.st_blocks) * 512,
                 born: Double(status.st_birthtimespec.tv_sec))
        }
    }

    // MARK: Ergebnis

    private func displayName(_ path: String) -> String {
        let name = (path as NSString).lastPathComponent
        return name.lowercased().hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    private func result(maxFilesShown: Int = 300) -> [WritingProgram] {
        let grouped = Dictionary(grouping: files) { $0.value.program }
        return Set(programs.keys).union(grouped.keys).map { path in
            let program = programs[path]
            let list = (grouped[path] ?? []).map {
                WrittenFile(path: $0.key, grown: max(0, $0.value.size - $0.value.base), guessed: $0.value.guessed, gone: $0.value.gone)
            }.sorted { ($0.grown, $1.path) > ($1.grown, $0.path) }
            return WritingProgram(path: path, name: displayName(path), written: program?.written ?? 0,
                                  perSecond: (program?.recent.reduce(0) { $0 + $1.bytes } ?? 0) / 5,
                                  files: Array(list.prefix(maxFilesShown)))
        }.sorted { ($0.path.isEmpty ? 1 : 0, -$0.written, $0.path) < ($1.path.isEmpty ? 1 : 0, -$1.written, $1.path) }
    }
}
