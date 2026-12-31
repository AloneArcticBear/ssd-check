//claude
// Prüft Scanner, Regeln und Papierkorb mit eigenen Testordnern. Start: ./test.sh
import CryptoKit
import Foundation

// Hilfsprozess für den Test "läuft gerade"
if ProcessInfo.processInfo.environment["NUR_WARTEN"] != nil { sleep(10); exit(0) }

// Hilfsprozess für den Test "Beobachten": schreibt in Stücken und benennt eine Datei am Ende um
if let folder = ProcessInfo.processInfo.environment["NUR_SCHREIBEN"] {
    let piece = Data((0..<Int(MB)).map { _ in UInt8.random(in: 0...255) })
    let log = FileHandle(forWritingAtPath: folder + "/alt.log")!
    try log.seekToEnd()
    FileManager.default.createFile(atPath: folder + "/neu.tmp", contents: nil)
    let new = FileHandle(forWritingAtPath: folder + "/neu.tmp")!
    for _ in 0..<6 {
        for _ in 0..<4 { log.write(piece) }
        new.write(piece)
        fsync(log.fileDescriptor); fsync(new.fileDescriptor)
        usleep(400_000)
    }
    rename(folder + "/neu.tmp", folder + "/neu.dat")
    sleep(2)
    exit(0)
}

let files = FileManager.default
let base = resolved(NSTemporaryDirectory())! + "/ssd-check-test-\(getpid())"
let home = base + "/home"
var failures = 0

func check(_ name: String, _ ok: Bool) {
    print(ok ? "OK      \(name)" : "FEHLER  \(name)")
    if !ok { failures += 1 }
}
func make(_ path: String, mb: Int = 0) {
    let full = home + "/" + path
    try! files.createDirectory(atPath: (full as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    files.createFile(atPath: full, contents: Data(repeating: 1, count: mb * Int(MB)))
}
func exists(_ path: String) -> Bool { files.fileExists(atPath: home + "/" + path) }

make("proj ü/package.json"); make("proj ü/node_modules/a/x", mb: 5)
make("ohne/node_modules/x", mb: 5)
make(".vscode/e/package.json"); make(".vscode/e/node_modules/x", mb: 5)
make("rust/Cargo.toml"); make("rust/target/x", mb: 4)
make("py/.venv/pyvenv.cfg"); make("py/.venv/x", mb: 3)
make("Library/Caches/Foo/x", mb: 6); make("Library/Caches/com.apple.x/x", mb: 6)
make("Library/Application Support/Autodesk/webdeploy/x", mb: 7)
let support = "Library/Application Support/"
make(support + "Weg Software/x", mb: 3); make(support + "Weg Software/tief/y", mb: 2)
var old = [timeval(tv_sec: 1_800_000_000, tv_usec: 0), timeval(tv_sec: 1_577_880_000, tv_usec: 0)]
for name in ["x", "tief/y"] { utimes(home + "/" + support + "Weg Software/" + name, &old) }
make(support + "Da/x", mb: 3); make(support + "AddressBook/x", mb: 3); make(support + "com.apple.y/x", mb: 3)
make("i.dmg", mb: 8); try! files.linkItem(atPath: home + "/i.dmg", toPath: home + "/j.dmg")
make(".Trash/x", mb: 2); make("klein/a"); make("klein/b")
make("Documents/x"); chmod(home + "/Documents", 0)
symlink("/", home + "/link")

let result = try scan(home)
let apps = InstalledApps(names: ["Da", "UltiMaker Cura", "Music"], identifiers: ["com.jetbrains.pycharm", "app.x.Y"])
let rules = Rules(home: home, minSize: MB, installed: apps)
let found = rules.suggestions(for: result.root)
let paths = Set(found.map { relative($0.path, to: home)! })
let installer = paths.contains("i.dmg") ? "i.dmg" : "j.dmg"
check("genau die erwarteten Vorschläge", paths == ["proj ü/node_modules", "rust/target", "py/.venv",
      "Library/Caches/Foo", "Library/Application Support/Autodesk/webdeploy", installer, ".Trash",
      support + "Weg Software", support + "Da"])
check("Reste erkannt", Set(found.filter(\.leftover).map(\.title)) == ["Weg Software"])
check("App-Daten nie sicher", !found.contains { $0.category == .appData && $0.safe })
check("App-Zuordnung", ["cura", "JetBrains", "app.x.Y", "Da"].allSatisfy(apps.matches)
      && !["Sidify Music Converter", "WavePad", "HitPaw Software"].contains(where: apps.matches))
check("Stufen", Set(found.filter(\.safe).map(\.title)) == ["node_modules", "Rust-Build", "Foo"])
let sum = 5 + 5 + 5 + 4 + 3 + 6 + 6 + 7 + 8 + 2 + 5 + 3 + 3 + 3
check("Hardlink und Symlink zählen nicht mit", result.root.size / MB == Int64(sum))
check("gesperrter Ordner gemeldet", rules.blockedFolders(in: result.root) == ["~/Documents"])
check("falscher Ordner wirft Fehler", (try? scan("/gibtsnicht")) == nil)
check("Abbruch", { do { _ = try scan("/usr", isCancelled: { true }); return false } catch { return true } }())

let question = textForAI(found.first { $0.title == "Weg Software" }!.node, home: home, installed: apps, hint: "Test")
check("KI-Text nennt Änderungsdatum", question.contains("Zuletzt geändert (nur größere Dateien): 2020-01-01"))
check("KI-Text", question.contains("Pfad: ~/\(support)Weg Software\n") && question.contains("keine gefunden")
      && question.contains("- tief/") && question.contains("  - y:") && !question.contains(home))

let advice = overviewForAI(result.root, suggestions: found, disk: (free: 10 * MB, total: 100 * MB), unreadable: 1, home: home)
check("KI-Übersicht nennt alle Vorschläge", found.allSatisfy { advice.contains("| ~/\(relative($0.path, to: home)!) |") })
check("KI-Übersicht", advice.contains("frei von") && advice.contains("Nicht lesbar") && advice.contains("zuletzt geändert 2020-01-01")
      && advice.contains("Rest einer gelöschten App") && advice.contains("node_modules/: ") && advice.contains("(siehe Vorschläge)")
      && !advice.contains(home))
let short = overviewForAI(result.root, suggestions: found, disk: nil, unreadable: 0, home: home, maxSuggestions: 2, maxFolders: 3)
check("KI-Übersicht bleibt kurz", short.contains("und \(found.count - 2) kleinere") && !short.contains("SSD:")
      && short.components(separatedBy: "darin):")[1].components(separatedBy: "\n\n")[0].components(separatedBy: "- ").count == 4)

// Sprachen: jeder Text aus dem Quelltext muss überall übersetzt sein, mit denselben Platzhaltern.
func matches(_ pattern: String, _ text: String) -> [String] {
    let found = try! NSRegularExpression(pattern: pattern).matches(in: text, range: NSRange(text.startIndex..., in: text))
    return found.map { String(text[Range($0.range(at: $0.numberOfRanges - 1), in: text)!]) }
}
var german = Set(Rules.known.values.flatMap { [$0.title, $0.hint] })
for name in try files.contentsOfDirectory(atPath: "Sources") where name.hasSuffix(".swift") {
    let source = try String(contentsOfFile: "Sources/" + name, encoding: .utf8)
    german.formUnion(matches(#"(?<![A-Za-z])t\("([^"]*)""#, source))
    if ["Rules.swift", "Sorting.swift", "FolderModel.swift"].contains(name) {
        german.formUnion(matches(#"(?:case |, )\w+ = "([^"]*)""#, source))
    }
}
check("Texte gefunden", german.count > 200 && german.contains("Galerie") && german.contains("Größe"))
for code in Language.all.map(\.code) where code != "de" {
    let texts = NSDictionary(contentsOfFile: "Languages/\(code).lproj/Localizable.strings") as? [String: String] ?? [:]
    let wrong = german.symmetricDifference(texts.keys).union(texts.filter {
        $0.value.isEmpty || Set(matches("(%[0-9])", $0.key)) != Set(matches("(%[0-9])", $0.value)) }.map(\.key))
    check("Übersetzung \(code) vollständig" + wrong.sorted().map { "\n        \($0)" }.joined(), wrong.isEmpty)
}
let first = found.first { $0.title == "node_modules" }!
Language.load("en", from: "Languages")
check("Englisch", first.hint == "Can be restored with 'npm install'." && t("%1 frei von %2", "50% %2", 7) == "50% %2 free of 7"
      && protectionReason(home, home: home) == "This is your home folder."
      && overviewForAI(result.root, suggestions: found, disk: nil, unreadable: 0, home: home).contains("| safe | ~/proj ü/node_modules | Development |"))
Language.load("de", from: "Languages")
check("zurück auf Deutsch", first.hint == "Mit 'npm install' wiederherstellbar.")
check("Zahlen auf Deutsch", formatted(1_500_000) == "1,5\u{a0}MB" || formatted(1_500_000) == "1,5 MB")
check("Sprache wie macOS", Language.best(for: ["en-GB", "de"]) == "en" && Language.best(for: ["fr-CA"]) == "fr")

// Belegter, aber nicht gescannter Platz. Zum Vergleich dient "df".
let df = Process(), dfOutput = Pipe()
df.executableURL = URL(fileURLWithPath: "/bin/df")
df.arguments = ["-k", dataVolume]
df.standardOutput = dfOutput
try df.run()
let dfLine = String(decoding: dfOutput.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n").last ?? ""
let dfUsed = (Int64(dfLine.split(separator: " ")[2]) ?? 0) * 1024
let space = SpaceCheck.now()
check("belegter Platz wie df", dfUsed > 0 && abs((space?.dataUsed ?? 0) - dfUsed) < 200 * MB && (space?.system ?? 0) > 1024 * MB)
let example = SpaceCheck(dataUsed: 200 * 1024 * MB, system: 30 * 1024 * MB)
check("fehlender Platz", example.missing(found: 96 * 1024 * MB) == 104 * 1024 * MB && example.missing(found: 198 * 1024 * MB) == nil
      && example.missing(found: 210 * 1024 * MB) == nil)
check("KI-Übersicht nennt fehlenden Platz", overviewForAI(result.root, suggestions: [], disk: nil, unreadable: 0, home: home,
      missing: 5_000_000_000, system: 7_000_000_000).contains("im Scan nicht gefunden: 5") && !advice.contains("im Scan nicht gefunden"))

// Freie Auswahl: gesperrte und erlaubte Orte
let locked = ["/", "/System/x", "/Library/x/y", "/usr/local/x", "/private/var/x", "/Users", "/Users/andere/x", "/Applications",
              "/Applications/A.app/Contents", "/Volumes/Platte", home, home + "/Documents", home + "/Library",
              home + "/Library/Caches", home + "/Library/Keychains/x", home + "/Library/Mobile Documents/x",
              home + "/Library/Preferences/x", home + "/Library/Application Support/AddressBook",
              home + "/Library/Containers/com.apple.mail/Data", home + "/.ssh/id", home + "/.Trash/x",
              home + "/Library/CloudStorage/x", home + "/Library/com.apple.x", home + "/Library/Group Containers/x"]
let allowed = ["/Applications/A.app", "/Volumes/Platte/x", "/Users/Shared/x", home + "/Documents/x", home + "/projekt",
               home + "/Library/Application Support/Weg", home + "/Library/Caches/Foo/tief",
               home + "/Library/Parallels", home + "/Library/Parallels/Downloads/x.iso"]
check("gesperrte Orte: " + locked.filter { protectionReason($0, home: home) == nil }.joined(separator: ", "),
      locked.allSatisfy { protectionReason($0, home: home) != nil })
check("erlaubte Orte: " + allowed.filter { protectionReason($0, home: home) != nil }.joined(separator: ", "),
      allowed.allSatisfy { protectionReason($0, home: home) == nil })
let never = ["/", "/System/Library", "/usr", "/usr/bin/x", "/private/var/db", "/Library", "/Library/Keychains/x", "/Library/Application Support",
             "/Library/Application Support/com.apple.TCC", "/Users", "/Volumes/X", "/opt", "/usr/local", "/Applications", "/neu/x", home, home + "/Library",
             home + "/library/keychains/x", home + "/Library/Preferences", home + "/Library/Mobile Documents", home + "/Documents", home + "/.Trash/x",
             home + "/Library/Mail/../Keychains"]
let unlockable = ["/usr/local/texlive", "/opt/homebrew", "/Library/Application Support/Blackmagic Design", "/Applications/TeX/x.app",
                  home + "/.ssh", home + "/Library/Messages", home + "/Library/Containers/com.apple.Safari", home + "/Library/Mobile Documents/x"]
check("nie freischaltbar: " + never.filter { !isHardLocked($0, home: home) }.joined(separator: ", "), never.allSatisfy { isHardLocked($0, home: home) })
check("freischaltbar: " + unlockable.filter { isHardLocked($0, home: home) || protectionReason($0, home: home) == nil }.joined(separator: ", "),
      unlockable.allSatisfy { !isHardLocked($0, home: home) && protectionReason($0, home: home) != nil })
check("Cloud erkannt", isInCloud(home + "/Library/Mobile Documents/x", home: home) && !isInCloud(home + "/Library/Mail", home: home))

func own(_ node: Node) -> Suggestion {
    Suggestion(node: node, path: node.path, category: .own, safe: false, title: node.name, hint: "")
}
func child(_ node: Node, _ name: String) -> Node { node.children.first { $0.name == name }! }
let project = child(result.root, "ohne"), inner = child(project, "node_modules")
var selection = Selection()
selection.set(own(inner), true); selection.set(own(project), true)
check("äußerer Ordner ersetzt inneren", selection.count == 1 && selection.size == project.size && selection.covers(inner.path))
selection.set(own(inner), true)
check("innerer zählt nicht doppelt", selection.count == 1)
selection.set(own(child(result.root, "py")), true); selection.set(own(project), false)
check("abwählen", selection.count == 1 && !selection.contains(project.path))
check("ähnlicher Name ist nicht enthalten", !selection.covers(home + "/pyx"))

let small = child(result.root, "klein"), smallSize = small.size
expandSmallFiles(small.children.first { $0.kind == .smallFiles }!)
check("kleine Dateien einzeln", Set(small.children.map(\.name)) == ["a", "b"] && small.size == smallSize)

// Sortierung
func file(_ name: String, _ size: Int64) -> Node { Node(name: name, kind: .file, parent: nil, size: size) }
let sample = [file("b2.txt", 5), file("b10.txt", 9), file("Äpfel.jpg", 1), Node(name: "3 kleine Dateien", kind: .smallFiles, parent: nil, size: 7)]
var info: [Node.ID: Details] = [:]
info[sample[0].id] = Details(kind: "Text", app: "TextEdit", opened: Date(timeIntervalSince1970: 1), added: Date(timeIntervalSince1970: 3),
                             modified: Date(timeIntervalSince1970: 2), created: Date(timeIntervalSince1970: 9), tags: ["Rot"])
info[sample[1].id] = Details(kind: "Bild", app: "Preview", opened: Date(timeIntervalSince1970: 2), added: Date(timeIntervalSince1970: 1),
                             modified: Date(timeIntervalSince1970: 3), created: Date(timeIntervalSince1970: 8), tags: ["Blau"])
func order(_ mode: SortMode, _ ascending: Bool) -> [String] {
    sortNodes(sample, by: mode, ascending: ascending, details: info).map { String($0.name.prefix(3)) }
}
check("Name wie im Finder", order(.name, true) == ["Äpf", "b2.", "b10", "3 k"])
check("Name absteigend", order(.name, false) == ["b10", "b2.", "Äpf", "3 k"])
check("Größe", order(.size, false) == ["b10", "3 k", "b2.", "Äpf"])
check("Name rückwärts gelesen", order(.reversedName, true).first == "Äpf"
      && sortNodes([file("xa", 1), file("ab", 1), file("ca", 1)], by: .reversedName, ascending: true, details: [:]).map(\.name) == ["ca", "xa", "ab"])
check("Art, Programm, Tags", order(.kind, true).prefix(2) == ["b10", "b2."] && order(.app, true).prefix(2) == ["b10", "b2."]
      && order(.tags, true).prefix(2) == ["b10", "b2."])
check("Datumsangaben", order(.opened, false).first == "b10" && order(.added, false).first == "b2."
      && order(.modified, false).first == "b10" && order(.created, false).first == "b2.")
check("ohne Wert immer am Ende", order(.modified, true).suffix(2) == ["3 k", "Äpf"] && order(.modified, false).suffix(2) == ["3 k", "Äpf"])
let loadedDetails = Details.load(home + "/i.dmg", isFolder: false)
check("Angaben geladen", loadedDetails.kind != nil && loadedDetails.modified != nil && loadedDetails.created != nil && loadedDetails.added != nil)

func item(_ path: String) -> Suggestion { found.first { $0.path == home + "/" + path }! }
/// Ersatz-Papierkorb, damit der echte sauber bleibt.
func fakeTrash(_ path: String) throws {
    try files.moveItem(atPath: path, toPath: base + "/weg-" + UUID().uuidString)
}
func refused(_ name: String, _ item: Suggestion, _ reason: String) {
    do { try moveToTrash(item, home: home, using: fakeTrash); check(name, false) }
    catch { check(name, error.localizedDescription.contains(reason)) }
}
refused("Papierkorb selbst gesperrt", item(".Trash"), "im Finder")
for path in [home, base, "/", "/Users"] {
    refused("geschützt: \((path as NSString).lastPathComponent)",
            Suggestion(node: result.root, path: path, category: .caches, safe: true, title: "", hint: ""), "geschützt")
}

refused("eigene Auswahl: Standardordner", own(child(result.root, "Documents")), "Standardordner")
let ownItem = own(project)
let sizeBefore = result.root.size
try moveToTrash(ownItem, home: home, using: fakeTrash)
removeFromTree(project)
check("eigener Ordner verschoben", !exists("ohne") && result.root.size == sizeBefore - ownItem.size)
make("ohne/node_modules/x", mb: 1)

let before = result.root.size
let node = item("proj ü/node_modules")
try moveToTrash(node, home: home, using: fakeTrash)
removeFromTree(node.node)
check("verschoben", !exists("proj ü/node_modules") && exists("proj ü/package.json"))
check("Baum angepasst", result.root.size == before - node.size)
refused("schon weg", node, "Nicht mehr vorhanden")

try files.moveItem(atPath: home + "/py/.venv", toPath: base + "/venv")
try files.createSymbolicLink(atPath: home + "/py/.venv", withDestinationPath: home + "/ohne")
refused("Symlink untergeschoben", item("py/.venv"), "woanders")
check("Ziel des Symlinks unberührt", exists("ohne/node_modules/x"))

// Läuft gerade: dieses Testprogramm kopieren und aus dem Ordner starten.
try files.copyItem(atPath: resolved(CommandLine.arguments[0])!, toPath: home + "/rust/target/lauf")
let process = Process()
process.executableURL = URL(fileURLWithPath: home + "/rust/target/lauf")
process.environment = ["NUR_WARTEN": "1"]
try process.run()
usleep(400_000)
refused("läuft gerade", item("rust/target"), "Läuft gerade")
process.terminate()

// Fehlende Rechte erkennen: im schreibgeschützten Ordner darf nichts verschoben werden
make("fest/x"); chmod(home + "/fest", 0o555)
do { try systemTrash(home + "/fest/x"); check("fehlende Rechte erkannt", false) }
catch { check("fehlende Rechte erkannt", isPermissionProblem(error) && exists("fest/x")) }
chmod(home + "/fest", 0o755)
check("anderer Fehler ist kein Rechteproblem", !isPermissionProblem(TrashProblem("x")))

// Beobachten: ein eigenes Programm schreibt 24 MB in eine alte und 6 MB in eine neue Datei
let watched = base + "/beobachtet"
try files.createDirectory(atPath: watched, withIntermediateDirectories: true)
files.createFile(atPath: watched + "/alt.log", contents: Data(repeating: 1, count: 3 * Int(MB)))
let writerProgram = base + "/schreiber"
try files.copyItem(atPath: CommandLine.arguments[0], toPath: writerProgram)
sleep(2)        // damit die alte Datei sicher vor dem Beginn liegt
let watcher = WriteWatcher(home: home)
var seen: [WritingProgram] = []
let seenLock = NSLock()
watcher.start(folder: base) { list in seenLock.withLock { seen = list } }
let writer = Process()
writer.executableURL = URL(fileURLWithPath: writerProgram)
writer.environment = ["NUR_SCHREIBEN": watched]
try writer.run()
sleep(1)
files.createFile(atPath: watched + "/fremd.txt", contents: Data(repeating: 1, count: 100_000))
writer.waitUntilExit()
sleep(1)
watcher.stop()
let hit = seenLock.withLock { seen }.first { $0.name == "schreiber" }
func grown(_ name: String) -> Double { Double(hit?.files.first { $0.path == watched + "/" + name }?.grown ?? -1) / Double(MB) }
print("        geschrieben \(Double(hit?.written ?? -1) / Double(MB)) MB, alt.log +\(grown("alt.log")), neu.dat +\(grown("neu.dat"))")
check("Beobachten: Menge je Programm", (29.0...36).contains(Double(hit?.written ?? 0) / Double(MB)))
// Was vor dem ersten Bemerken geschrieben wurde, fehlt bei alten Dateien.
check("Beobachten: Zuwachs alter Datei", (15.5...24.5).contains(grown("alt.log")))
check("Beobachten: umbenannte neue Datei", (5.9...6.5).contains(grown("neu.dat"))
      && hit?.files.first { $0.path == watched + "/neu.tmp" }?.gone == true)
check("Beobachten: sofort geschlossene Datei gemeldet", seen.contains { $0.files.contains { $0.path == watched + "/fremd.txt" } })
check("App aus Pfad", programPath("/Applications/A.app/Contents/Frameworks/B.app/Contents/MacOS/b") == "/Applications/A.app"
      && programPath("/usr/bin/x") == "/usr/bin/x")

// Andere Benutzer, nachgestellt in einem eigenen Ordner
let users = base + "/Users"
func put(_ path: String, _ mb: Int = 1) {
    let full = users + "/" + path
    try! files.createDirectory(atPath: (full as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    files.createFile(atPath: full, contents: Data(repeating: 1, count: mb * Int(MB)))
}
func there(_ path: String) -> Bool { files.fileExists(atPath: users + "/" + path) }
put("ich/a"); put("Shared/a"); put("gast/Movies/Film 'ü\" $(x).mov", 3); put("gast/Movies/b.mov"); put("gast/alt/tief/x", 2)
put("gast/klein/k", 0); put("gast/.ssh/id"); put("gast/Library/Keychains/k"); put("gast/.Trash/b.mov"); put("zwei/x")
put("gast/Library/Parallels/Downloads/w.iso")
try files.createSymbolicLink(atPath: users + "/link", withDestinationPath: home)
let lockedTree = Node(name: "a", kind: .folder, parent: nil)
let lockedChild = Node(name: "b", kind: .folder, parent: lockedTree)
lockedTree.children = [lockedChild, Node(name: "c", kind: .file, parent: lockedTree, size: 1)]
lockedChild.unreadable = true
check("gesperrte Ordner gezählt", unreadableFolders(in: lockedTree) == 1 && unreadableFolders(in: lockedTree.children[1]) == 0)
check("andere Benutzer", otherUsers(home: users + "/ich", users: users) == ["gast", "zwei"])
check("eigener Ordner zählt nicht", otherUser(of: users + "/ich/a", home: users + "/ich", users: users) == nil
      && otherUser(of: users + "/Shared/a", home: users + "/ich", users: users) == nil
      && otherUser(of: users + "/ich2/a", home: users + "/ich", users: users) == "ich2")

let tree = try scan(users).root
let sent = try JSONEncoder().encode(adminScan(["gast", "zwei"], users: users))
let received = try JSONDecoder().decode(AdminScan.self, from: sent)
let oldSize = tree.size
let oldCount = tree.children.count
let gast = tree.children.first { $0.name == "gast" }!
removeFromTree(gast.children.first { $0.name == "Movies" }!)      // als wäre es vorher nicht lesbar gewesen
graft(received, into: tree)
check("Scan eingesetzt", tree.size == oldSize && tree.children.count == oldCount
      && findNode(users + "/gast/alt/tief/x", in: tree)?.size == 2 * MB)
check("Symlink als Benutzer abgelehnt", (try? adminScan(["link"], users: users)) == nil && (try? adminScan(["../x"], users: users)) == nil)

func adminItem(_ path: String) -> AdminItem {
    let node = findNode(users + "/" + path, in: tree)
    return AdminItem(path: users + "/" + path, inode: node?.inode ?? 0, isFolder: node?.kind == .folder)
}
let film = "gast/Movies/Film 'ü\" $(x).mov"
let answers = try adminTrashAll([adminItem(film), adminItem("gast/Movies/b.mov"), adminItem("gast/Movies"), adminItem("gast"),
                                 adminItem("gast/.ssh"), adminItem("gast/Library/Keychains"), adminItem("gast/.Trash/b.mov"),
                                 AdminItem(path: users + "/gast/alt/../Movies/b.mov", inode: 1, isFolder: false),
                                 AdminItem(path: users + "/Shared/a", inode: 1, isFolder: false),
                                 AdminItem(path: "/etc/hosts", inode: 1, isFolder: false)], users: users)
check("fremde Datei im Papierkorb des Besitzers", answers[0] == "" && !there(film) && there("gast/.Trash/Film 'ü\" $(x).mov"))
check("Papierkorb überschreibt nichts", answers[1] == "" && there("gast/.Trash/b.mov") && there("gast/.Trash/b 2.mov"))
check("Geschütztes bleibt", zip(answers[2...], ["Standardordner", "geschützt", "Schlüssel", "Wichtige Daten", "Papierkorb", "geschützt", "geschützt", "geschützt"]).allSatisfy { $0.contains($1) } && there("gast/.ssh/id") && there("gast/Library/Keychains/k") && there("Shared/a"))

check("Programmordner in fremder Library", try adminTrashAll([adminItem("gast/Library/Parallels")], users: users) == [""]
      && !there("gast/Library/Parallels") && there("gast/.Trash/Parallels/Downloads/w.iso"))

let deep = adminItem("gast/alt/tief")
try files.moveItem(atPath: users + "/gast/alt", toPath: users + "/gast/neu")
try files.createSymbolicLink(atPath: users + "/gast/alt", withDestinationPath: users + "/gast/neu")
check("Symlink im Pfad abgelehnt", try adminTrashAll([deep], users: users)[0].contains("woanders") && there("gast/neu/tief/x"))
let swapped = adminItem("zwei/x")
try files.moveItem(atPath: users + "/zwei/x", toPath: users + "/zwei/y"); put("zwei/x")
check("ausgetauschte Datei abgelehnt", try adminTrashAll([swapped], users: users)[0].contains("verändert") && there("zwei/x"))
put("zwei/z"); let fresh = try scan(users + "/zwei").root.children.first { $0.name == "z" }!
check("Papierkorb wird angelegt", try adminTrashAll([AdminItem(path: users + "/zwei/z", inode: fresh.inode, isFolder: false)], users: users) == [""]
      && there("zwei/.Trash/z"))
for name in ["Messages", "Keychains"] {
    try FileManager.default.createDirectory(atPath: users + "/zwei/Library/" + name, withIntermediateDirectories: true)
}
func lockedItem(_ name: String, _ unlocked: Bool) -> AdminItem {
    var status = stat()
    lstat(users + "/zwei/Library/" + name, &status)
    return AdminItem(path: users + "/zwei/Library/" + name, inode: UInt64(status.st_ino), isFolder: true, unlocked: unlocked)
}
let unlockAnswers = try adminTrashAll([lockedItem("Messages", false), lockedItem("Keychains", true), lockedItem("Messages", true)], users: users)
check("Freischalten bei anderen Benutzern", unlockAnswers.map(\.isEmpty) == [false, false, true])

// Papierkorb eines anderen Benutzers endgültig leeren
func trashItem(_ path: String) -> AdminItem {
    var status = stat()
    lstat(users + "/" + path, &status)
    return AdminItem(path: users + "/" + path, inode: UInt64(status.st_ino), isFolder: status.st_mode & S_IFMT == S_IFDIR)
}
func empty(_ items: AdminItem...) throws -> [String] { try adminEmptyTrashAll(items, users: users) }
let bin = "leer/.Trash/"
for number in 0..<3000 { put(bin + "voll/viele/\(number)", 0) }
for number in 0..<600 { put(bin + "voll/ordner/\(number)/x", 0) }
put(bin + "voll/ü 'x' $(y)\n/z", 0); put(bin + "einzeln"); put(bin + "voll 2/x"); put(bin + "nachbar"); put("leer/ziel/x")
try files.createSymbolicLink(atPath: users + "/" + bin + "voll/link", withDestinationPath: users + "/leer/ziel")
try files.createSymbolicLink(atPath: users + "/" + bin + "link", withDestinationPath: users + "/leer/ziel")
check("Papierkorb: Ordner und Datei gelöscht", try empty(trashItem(bin + "voll"), trashItem(bin + "einzeln")) == ["", ""]
      && !there(bin + "voll") && !there(bin + "einzeln"))
check("Papierkorb: Ziel eines Symlinks und Nachbarn bleiben", there("leer/ziel/x") && there(bin + "nachbar") && there(bin + "voll 2/x"))
check("Papierkorb: nur der Link selbst gelöscht", try empty(trashItem(bin + "link")) == [""] && there("leer/ziel/x")
      && Set(try files.contentsOfDirectory(atPath: users + "/" + bin)) == ["nachbar", "voll 2"])

var wrong = trashItem(bin + "nachbar"); wrong.inode += 1
var wrongType = trashItem(bin + "nachbar"); wrongType.isFolder = true
check("Papierkorb: falscher Inode oder Typ", try empty(wrong, wrongType).allSatisfy { $0.contains("verändert") } && there(bin + "nachbar"))
put(".versteckt/.Trash/x"); put("Shared/.Trash/x")
let forbidden = ["leer/.Trash", bin, bin + ".", bin + "..", bin + "voll 2/x", bin + "/nachbar", bin + "nachbar/", "leer/ziel/x", "leer",
                 "leer/ziel/../.Trash/nachbar", "./leer/.Trash/nachbar", "../Users/leer/.Trash/nachbar", "Shared/.Trash/x",
                 ".versteckt/.Trash/x", bin + "voll 2/\u{301}x", bin + "nachbar\0x", ""]
let refusals = try adminEmptyTrashAll(forbidden.map(trashItem) + [AdminItem(path: "/etc/hosts", inode: 1, isFolder: false)], users: users)
check("Papierkorb: unerlaubte Pfade", refusals.allSatisfy { $0.contains("geschützt") }
      && ["leer/ziel/x", bin + "nachbar", bin + "voll 2/x", "Shared/.Trash/x", ".versteckt/.Trash/x"].allSatisfy(there))
check("isInOtherTrash", isInOtherTrash(users + "/" + bin + "nachbar", home: users + "/ich", users: users)
      && isInOtherTrash(users + "/" + bin + "nachbar", home: nil, users: users)
      && !isInOtherTrash(users + "/" + bin + "nachbar", home: users + "/leer", users: users)
      && !forbidden.contains { isInOtherTrash(users + "/" + $0, home: users + "/ich", users: users) })

put("falsch/echt/x")
try files.createSymbolicLink(atPath: users + "/falsch/.Trash", withDestinationPath: users + "/falsch/echt")
check("Papierkorb: .Trash als Symlink abgelehnt", try empty(trashItem("falsch/.Trash/x"))[0].contains("woanders") && there("falsch/echt/x"))
try files.createSymbolicLink(atPath: users + "/verlinkt", withDestinationPath: users + "/leer")
check("Papierkorb: Benutzerordner als Symlink abgelehnt", try empty(trashItem("verlinkt/.Trash/nachbar"))[0].contains("woanders") && there(bin + "nachbar"))
for program in ["/voll 2/x", "/VOLL 2/x"] {
    do {
        try adminEmptyTrash(trashItem(bin + "voll 2"), users: users, programs: [users + "/leer/.Trash" + program])
        check("Papierkorb: läuft gerade", false)
    } catch { check("Papierkorb: läuft gerade", error.localizedDescription.contains("Läuft gerade") && there(bin + "voll 2/x")) }
}

put(bin + "fest/unten/zu"); put(bin + "zu")
for path in ["fest/unten/zu", "zu"] { chflags(users + "/" + bin + path, UInt32(UF_IMMUTABLE)) }
for number in 0..<20 { put(bin + "fest/unten/\(number)", 0); put(bin + "fest/\(number)", 0) }
let stuck = try empty(trashItem(bin + "fest"), trashItem(bin + "zu"))
let left = files.subpaths(atPath: users + "/" + bin + "fest")?.count ?? 0
check("Papierkorb: gesperrte Datei gemeldet", stuck[0].contains("„zu“ ist gesperrt") && stuck[0].contains("Ein Teil") == (left < 42)
      && stuck[1] == "„zu“ ist gesperrt." && there(bin + "fest/unten/zu") && there(bin + "zu"))
for path in ["fest/unten/zu", "zu"] { chflags(users + "/" + bin + path, 0) }
check("Papierkorb: nach dem Entsperren gelöscht", try empty(trashItem(bin + "fest"), trashItem(bin + "zu")) == ["", ""] && !there(bin + "fest"))

// Tiefer als jeder erlaubte Pfad, dazu nur wenige offene Dateien erlaubt
put(bin + "tief/x", 0)
var level = open(users + "/" + bin + "tief", O_RDONLY)
for _ in 0..<1000 {
    mkdirat(level, "ordner", 0o700)
    let next = openat(level, "ordner", O_RDONLY)
    close(level); level = next
}
check("Papierkorb: tiefer Ordner angelegt", level >= 0)
close(level)
var limit = rlimit(); getrlimit(RLIMIT_NOFILE, &limit)
var few = rlimit(rlim_cur: 40, rlim_max: limit.rlim_max); setrlimit(RLIMIT_NOFILE, &few)
let deepAnswer = try empty(trashItem(bin + "tief"))
setrlimit(RLIMIT_NOFILE, &limit)
check("Papierkorb: sehr tiefer Ordner gelöscht" + deepAnswer[0], deepAnswer == [""] && !there(bin + "tief") && there(bin + "nachbar"))

// Updates
check("Versionen vergleichen", isNewer("1.4.1", than: "1.4") && isNewer("1.10", than: "1.9.9") && isNewer("v2", than: "1.5") && !isNewer("1.4", than: "1.4.0")
      && !isNewer("1.3", than: "1.4") && !isNewer("1.x", than: "1.0") && !isNewer("", than: "0"))
func answer(_ url: String, digest: String?, draft: Bool = false) -> Data {
    let asset = ["name": "SSD-Check-9.1.zip", "browser_download_url": url, "digest": digest]
    return try! JSONSerialization.data(withJSONObject: ["tag_name": "v9.1", "draft": draft, "prerelease": false, "assets": [asset.compactMapValues { $0 }]])
}
let goodURL = releasePage + "/download/v9.1/SSD-Check-9.1.zip", goodDigest = "sha256:" + String(repeating: "a", count: 64)
check("Update erkannt", parseRelease(answer(goodURL, digest: goodDigest))?.version == "9.1")
check("Unsichere Updates abgelehnt", [answer("https://example.com/SSD-Check-9.1.zip", digest: goodDigest), answer(goodURL, digest: nil),
      answer(goodURL, digest: "sha256:ab"), answer(goodURL, digest: goodDigest, draft: true), Data("x".utf8)].allSatisfy { parseRelease($0) == nil })
let noon = Date()
check("Einmal am Tag suchen", updateCheckDue(last: nil) && !updateCheckDue(last: noon - 3600, now: noon) && updateCheckDue(last: noon - 90_000, now: noon)
      && updateCheckDue(last: noon + 90_000, now: noon))

func makeApp(_ folder: String, version: String, id: String = appIdentifier) throws -> URL {
    let app = URL(fileURLWithPath: base + "/" + folder + "/SSD-Check.app")
    try files.createDirectory(at: app.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
    try files.copyItem(atPath: CommandLine.arguments[0], toPath: app.path + "/Contents/MacOS/SSD-Check")
    NSDictionary(dictionary: ["CFBundleIdentifier": id, "CFBundleExecutable": "SSD-Check", "CFBundlePackageType": "APPL",
                              "CFBundleShortVersionString": version, "LSMinimumSystemVersion": "14.0"]).write(to: app.appendingPathComponent("Contents/Info.plist"), atomically: true)
    tool("/usr/bin/codesign", ["--force", "--sign", "-", app.path])
    return app
}
func tool(_ program: String, _ arguments: [String]) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: program); process.arguments = arguments; process.standardError = FileHandle.nullDevice
    try! process.run(); process.waitUntilExit()
}
func pack(_ app: URL) throws -> (Data, Release) {
    let zip = base + "/update-\(UUID().uuidString).zip"
    tool("/usr/bin/ditto", ["-c", "-k", "--keepParent", app.path, zip])
    let data = try Data(contentsOf: URL(fileURLWithPath: zip))
    return (data, Release(version: "9.1", download: URL(string: goodURL)!, sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()))
}
func installedVersion(_ app: URL) -> String? { NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String }
let oldApp = try makeApp("alt", version: "1.0")
let (update, updateRelease) = try pack(makeApp("neu", version: "9.1"))
func refuses(_ data: Data, _ release: Release) -> Bool {
    do { try installUpdate(data, release: release, app: oldApp, signer: nil); return false } catch { return installedVersion(oldApp) == "1.0" }
}
check("Update: falsche Prüfsumme", refuses(update + Data([0]), updateRelease))
let (foreign, foreignRelease) = try pack(makeApp("fremd", version: "9.1", id: "com.example.x"))
check("Update: fremde App", refuses(foreign, foreignRelease))
let (other, otherRelease) = try pack(makeApp("falsch", version: "8.0"))
check("Update: falsche Version", refuses(other, otherRelease))
let damaged = try makeApp("defekt", version: "9.1")
try Data("x".utf8).write(to: damaged.appendingPathComponent("Contents/zusatz"))
let (bad, badRelease) = try pack(damaged)
check("Update: kaputte Signatur", refuses(bad, badRelease))
chmod(base + "/alt", 0o500)
check("Update: Ordner nicht änderbar", refuses(update, updateRelease))
chmod(base + "/alt", 0o700)
check("Update: geschützter Ort erkannt", reasonNotToReplace(URL(fileURLWithPath: "/private/var/x/AppTranslocation/y/d/SSD-Check.app")) != nil)
do { try installUpdate(update, release: updateRelease, app: oldApp); check("Update: fremdes Zertifikat", false) } catch {
    check("Update: fremdes Zertifikat", installedVersion(oldApp) == "1.0")
}
try installUpdate(update, release: updateRelease, app: oldApp, signer: nil)
check("Update installiert", try installedVersion(oldApp) == "9.1" && (try files.contentsOfDirectory(atPath: base + "/alt")) == ["SSD-Check.app"])

// Schnappschüsse
let shots = parseSnapshots("Snapshots for disk /:\ncom.apple.TimeMachine.2026-12-30-142807.local\ncom.apple.TimeMachine.2026-12-31-002939.local\nanderes.2026.local\n", zone: TimeZone(identifier: "UTC")!)
check("Schnappschüsse gelesen", shots.map(\.timeIntervalSince1970) == [1_798_676_979, 1_798_640_887])
check("Schnappschüsse von macOS", localSnapshots() != nil)

// Doppelte Dateien
let dupes = base + "/kopien"
func write(_ path: String, _ seed: UInt8, size: Int = 1_500_000, middle: UInt8 = 0) throws {
    var data = Data(repeating: seed, count: size)
    data[size / 2] = middle
    try files.createDirectory(atPath: ((dupes + "/" + path) as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    try data.write(to: URL(fileURLWithPath: dupes + "/" + path))
}
try write("a/bild.jpg", 1); try write("b/anders benannt.jpg", 1); try write("a/fast gleich.jpg", 1, middle: 9)
try write("a/klein.txt", 2, size: 5000); try write("b/klein.txt", 2, size: 5000)
try write("Library/x", 1); try write(".versteckt/x", 1); try write("node_modules/x", 1)
try write("a/P.app/Contents/x", 3); try write("b/P.app/Contents/x", 3); try write("c/P.app/Contents/x", 3); try write("c/P.app/Contents/y", 4, size: 10)
clonefile(dupes + "/a/bild.jpg", dupes + "/a/klon.jpg", 0)
link(dupes + "/a/fast gleich.jpg", dupes + "/a/hardlink.jpg")
let dupeRoot = try scan(dupes).root    // muss leben, sonst fehlen den Pfaden die oberen Ordner
let candidates = withExtendedLifetime(dupeRoot) { duplicateCandidates(dupeRoot, home: dupes).map(\.path) }
check("Kandidaten für Kopien: \(candidates.count)", candidates.count == 7 && candidates.allSatisfy { $0.hasPrefix(dupes) } && !candidates.contains { $0.contains("Library") || $0.contains("versteckt") || $0.contains("node_modules") || $0.contains("Contents") || $0.contains("klein") })
let copies = findDuplicates(candidates).map { group in (names: Set(group.map { String(candidates[$0.index].dropFirst(dupes.count + 1)) }), separate: separateCopies(group)) }
check("Kopien gefunden", Set(copies.map(\.names)) == [["a/bild.jpg", "a/klon.jpg", "b/anders benannt.jpg"], ["a/P.app", "b/P.app"]])
check("Klone teilen sich den Platz", copies.first { $0.names.count == 3 }?.separate == 2 && copies.first { $0.names.count == 2 }?.separate == 2)
check("Suche abgebrochen", findDuplicates(candidates, isCancelled: { true }).isEmpty)

// Apps samt Dateien
let mac = base + "/mac"
for path in ["Library/Application Support/com.foo.bar", "Library/Application Support/Bar", "Library/Application Support/Bar Pro", "Library/Caches/com.foo.bar.helper",
             "Library/Caches/com.foo.bar.pro", "Library/Caches/com.foo.barista", "Library/Containers/com.foo.bar", "Library/Group Containers/ABC.com.foo.bar",
             "Library/Saved Application State/com.foo.bar.savedState", "Library/Preferences", "Library/Keychains/com.foo.bar", "Library/Application Support/Dock"] {
    try files.createDirectory(atPath: mac + "/" + path, withIntermediateDirectories: true)
}
try Data().write(to: URL(fileURLWithPath: mac + "/Library/Preferences/com.foo.bar.plist"))
let bar = InstalledApp(path: "/Applications/Bar.app", name: "Bar", identifier: "com.foo.bar")
let barPro = InstalledApp(path: "/Applications/Bar Pro.app", name: "Bar Pro", identifier: "com.foo.bar.pro")
let barFiles = filesOf(bar, home: mac, all: [bar, barPro])
func short(_ list: [AppFile]) -> Set<String> { Set(list.map { String($0.path.dropFirst(mac.count + 9)) }) }
check("Dateien einer App: " + short(barFiles).sorted().joined(separator: ", "), short(barFiles.filter(\.sure)) == ["Application Support/com.foo.bar", "Caches/com.foo.bar.helper",
      "Containers/com.foo.bar", "Group Containers/ABC.com.foo.bar", "Saved Application State/com.foo.bar.savedState", "Preferences/com.foo.bar.plist"]
      && short(barFiles.filter { !$0.sure }) == ["Application Support/Bar"])
let twin = InstalledApp(path: "/x/Bar.app", name: "Bar", identifier: "com.foo.bar")
check("Zweite Kopie der App: nichts eindeutig", !filesOf(bar, home: mac, all: [bar, twin]).contains(where: \.sure))
check("App von macOS oder ohne Kennung", filesOf(InstalledApp(path: "/x", name: "Dock", identifier: "com.apple.dock"), home: mac, all: []).isEmpty
      && filesOf(InstalledApp(path: "/x", name: "", identifier: ""), home: mac, all: []).isEmpty)
try files.createDirectory(atPath: mac + "/Apps/Handy.app/Wrapper/H.app", withIntermediateDirectories: true)
NSDictionary(dictionary: ["CFBundleIdentifier": "com.foo.handy"]).write(toFile: mac + "/Apps/Handy.app/Wrapper/H.app/Info.plist", atomically: true)
check("iPhone-App erkannt", removableApps(in: [mac + "/Apps"]).map(\.identifier) == ["com.foo.handy"])
check("Apps aufgelistet", removableApps(in: ["/Applications"]).allSatisfy { !$0.identifier.hasPrefix("com.apple.") && $0.path.hasSuffix(".app") })

check("Ordner zum Öffnen", ["/", "/Users", "/Users/a", "/Users/a/Library/Caches", "/Applications"].allSatisfy { isContainer($0, home: "/Users/a") }
      && ["/System", "/Users/b", "/Users/a/.ssh", "/Users/a/Library/Mail"].allSatisfy { !isContainer($0, home: "/Users/a") })

// Speicher als Bild
let area = CGRect(x: 10, y: 20, width: 600, height: 400)
let mapSizes: [Double] = [600, 500, 300, 120, 80, 10, 5, 5, 1, 0.5]
let mapFrames = treemap(mapSizes, in: area)
let mapTotal = mapSizes.reduce(0, +)
check("Bild: Flächen stimmen", zip(mapSizes, mapFrames).allSatisfy { abs(Double($1.width * $1.height) - $0 / mapTotal * 240_000) < 0.5 })
check("Bild: nichts ragt heraus oder überlappt", mapFrames.allSatisfy { area.insetBy(dx: -0.01, dy: -0.01).contains($0) }
      && mapFrames.indices.allSatisfy { a in mapFrames.indices.allSatisfy { b in a >= b || mapFrames[a].insetBy(dx: 0.01, dy: 0.01).intersection(mapFrames[b].insetBy(dx: 0.01, dy: 0.01)).isEmpty } })
check("Bild: Sonderfälle", treemap([], in: area).isEmpty && treemap([0], in: area) == [.zero] && treemap([5], in: area) == [area] && treemap([1, 2], in: .zero).count == 2)

// Verlauf
func tree(_ name: String, _ size: Int64, _ children: [Node] = []) -> Node {
    let node = Node(name: name, kind: .folder, parent: nil, size: size * MB)
    node.children = children
    children.forEach { $0.parent = node }
    return node
}
let treeA = tree("/r", 1000, [tree("a", 500, [tree("tief", 400), tree("klein", 10)]), tree("b", 200), tree("c", 100, [tree("x", 60), tree("y", 40)])])
let treeB = tree("/r", 1330, [tree("a", 800, [tree("tief", 650), tree("klein", 10)]), tree("neu", 130), tree("c", 100, [tree("x", 10), tree("y", 90)]), tree("b", 200)])
let scanA = ScanRecord(treeA, fullAccess: true), scanB = ScanRecord(treeB, fullAccess: true)
let changed = changes(from: scanA, to: scanB)
check("Veränderungen", Dictionary(uniqueKeysWithValues: changed.map { ($0.path, $0.delta / MB) })
      == ["/r/a/tief": 250, "/r/a": 50, "/r/neu": 130, "/r/c/x": -50, "/r/c/y": 50, "/r": -100])
check("Veränderungen: Summe stimmt", changed.reduce(0) { $0 + $1.delta } == 330 * MB && changed.first?.path == "/r/a/tief" && changes(from: scanA, to: scanA).isEmpty)
let history = ScanHistory(home: base + "/verlauf")
for day in [5, 1, 9] { try history.save(ScanRecord(treeA, date: Date(timeIntervalSince1970: Double(day) * 86400), fullAccess: true)) }
check("Verlauf nach Reihenfolge, nicht nach Uhr", history.records(of: "/r").map { Int($0.date.timeIntervalSince1970) / 86400 } == [9, 1, 5] && history.records(of: "/x").isEmpty)
for _ in 0..<12 { try history.save(scanB) }
check("Verlauf begrenzt", history.records(of: "/r").count == 10)
history.clear()
check("Verlauf gelöscht", history.records(of: "/r").isEmpty)

// Ausnahmen
var skip = Exceptions(["/h/Zotero"])
check("Ausnahmen", skip.covers("/h/Zotero") && skip.covers("/h/Zotero/a/b") && skip.covers("/h") && !skip.covers("/h/Zotero2") && !Exceptions().covers("/h"))
skip.add("/h/Zotero/a"); skip.add("/h/b/c"); skip.add("/h/b")
check("Ausnahmen zusammengefasst", skip.paths == ["/h/Zotero", "/h/b"])
skip.remove("/h/b")
check("Ausnahme entfernt", skip.paths == ["/h/Zotero"])
let lessCandidates = withExtendedLifetime(dupeRoot) { duplicateCandidates(dupeRoot, home: dupes, exceptions: Exceptions([dupes + "/a"])).map(\.path) }
check("Ausnahmen bei Kopien", lessCandidates.count == 3 && !lessCandidates.contains { $0.hasPrefix(dupes + "/a/") })

// Warnung bei wenig Platz
var alarm = SpaceAlarm()
check("Warnung nur einmal, bis wieder Platz ist", [30, 19, 18, 21, 19, 23, 19].map { alarm.shouldWarn(free: $0, limit: 20) } == [false, true, false, false, false, false, true])
check("Freier Platz", (freeSpace("/") ?? 0) > 0)

// iCloud
let cloud = base + "/cloud"
for path in ["Library/Mobile Documents/com~apple~CloudDocs/film.mov", "Documents/gross.bin", "Downloads/nicht.bin", "Library/Caches/nicht.bin"] {
    try files.createDirectory(atPath: ((cloud + "/" + path) as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    try Data(repeating: 7, count: 11_000_000).write(to: URL(fileURLWithPath: cloud + "/" + path))
}
try Data(repeating: 7, count: 1_000_000).write(to: URL(fileURLWithPath: cloud + "/Documents/klein.bin"))
let cloudRoot = try scan(cloud).root
let cloudNodes = withExtendedLifetime(cloudRoot) { cloudCandidates(cloudRoot, home: cloud) }
check("iCloud-Kandidaten", Set(cloudNodes.map(\.name)) == ["film.mov", "gross.bin"])
check("Lokale Datei wird nie ausgelagert", !isSafeToEvict(cloud + "/Documents/gross.bin") && !isSafeToEvict(cloud + "/fehlt"))
var evicted: [String] = []
do { try evict("/a", isSafe: { _ in false }) { evicted.append($0) }; check("Unsicheres bleibt", false) } catch { check("Unsicheres bleibt", evicted.isEmpty) }
try evict("/a", isSafe: { _ in true }) { evicted.append($0) }
check("Sicheres wird ausgelagert", evicted == ["/a"])
let cloudBefore = cloudRoot.size, cloudSize = cloudNodes[0].size
shrinkInTree(cloudNodes[0])
check("Baum nach dem Auslagern", cloudRoot.size == cloudBefore - cloudSize && cloudNodes[0].size == 0 && cloudNodes[0].parent?.children.isEmpty == false)

// Weg über osascript, hier ohne Admin-Rechte
let odd = "a 'b' \"c\" $(x) ü\\ \n\u{2028}ende"
let sentArguments = try runAsAdmin(["/usr/bin/printf", "%s", odd], prompt: "", admin: false)
check("Argumente kommen vollständig an", String(decoding: sentArguments, as: UTF8.self) == odd + "\n")
let rows = AdminScan(rows: (0..<300_000).map { ScanRow(n: "Datei ü \($0)", p: -1, k: 1, s: 1, i: 1, u: 1.5, c: 2, x: false) })
try JSONEncoder().encode(rows).write(to: URL(fileURLWithPath: base + "/gross"))
let bigStart = Date()
let big = try JSONDecoder().decode(AdminScan.self, from: runAsAdmin(["/bin/cat", base + "/gross"], prompt: "", admin: false))
check("300.000 Einträge übertragen", big.rows.count == 300_000 && big.rows.last?.n == "Datei ü 299999")
print("        Dauer: \(Date().timeIntervalSince(bigStart)) s")

chmod(home + "/Documents", 0o700)
try files.removeItem(atPath: base)
print(failures == 0 ? "Alle Tests bestanden" : "\(failures) Fehler")
exit(failures == 0 ? 0 : 1)
