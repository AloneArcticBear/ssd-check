//claude
import AppKit
import SwiftUI

/// Kleines threadsicheres Signal zum Abbrechen eines Scans.
final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}

enum Page: Hashable {
    case overview, category(Category), folders, changes, duplicates, cloud, apps, snapshots, alarm, exceptions
}

@MainActor
final class AppModel: ObservableObject {
    enum Phase { case start, scanning, ready, moving }

    @Published var phase = Phase.start
    @Published var page: Page? = .overview
    @Published var progressFiles = 0
    @Published var progressPath = ""
    @Published var suggestions: [Suggestion] = []
    @Published var marked = Selection()
    @Published var blocked: [String] = []
    @Published var unreadable = 0
    @Published var root: Node?
    @Published var folder: Node?
    @Published var disk: (free: Int64, total: Int64)?
    @Published var space: SpaceCheck?       // nur nach einem Scan des ganzen Macs
    private var movedSize: Int64 = 0        // seit dem Scan verschoben, belegt im Papierkorb weiter Platz
    @Published var selectedNode: Node.ID?
    @Published var viewMode = ViewMode(rawValue: UserDefaults.standard.string(forKey: "Ansicht") ?? "") ?? .list {
        didSet { UserDefaults.standard.set(viewMode.rawValue, forKey: "Ansicht") }
    }
    @Published var sortMode = SortMode(rawValue: UserDefaults.standard.string(forKey: "Sortierung") ?? "") ?? .size {
        didSet { sortCache = [:]; UserDefaults.standard.set(sortMode.rawValue, forKey: "Sortierung") }
    }
    @Published var ascending = UserDefaults.standard.bool(forKey: "Aufsteigend") {
        didSet { sortCache = [:]; UserDefaults.standard.set(ascending, forKey: "Aufsteigend") }
    }
    @Published var details: [Node.ID: Details] = [:]
    var sortCache: [Node.ID: [Node]] = [:]
    var iconsPerRow = 1
    @Published var selectedSuggestion: UUID?
    @Published var preview: URL?
    @Published var copiedNode: Node.ID?
    @Published var listing = false          // Fenster mit allen sicheren oder allen zu prüfenden Vorschlägen
    @Published var listsSafe = true
    var asksAfterListing = false
    @Published var confirming = false
    @Published var busyText = ""
    @Published var scannedUsers: Set<String> = []   // andere Benutzer, mit Admin-Rechten gescannt
    @Published var unlocking: Suggestion?   // gesperrter Eintrag, für den gerade die Warnungen laufen
    @Published var unlockStep = 1
    var unlocked: [String: String] = [:]    // freigeschalteter Pfad und Grund der Sperre, gilt nur solange angekreuzt
    @Published var snapshots: [Date]?
    @Published var duplicates: [DuplicateGroup]?    // nil: noch nicht gesucht
    @Published var searchingDuplicates = false
    @Published var duplicateProgress = 0.0
    var duplicateFlag = CancelFlag()
    @Published var apps: [InstalledApp] = []
    @Published var appSearch = ""
    @Published var loadingRemoval = false
    @Published var removal: AppRemoval?     // App, deren Dateien gerade zur Auswahl stehen
    @Published var removalChoice: Set<UUID> = []
    @Published var removalRuns = false
    var removalConfirmed = false
    var parkedMarks: Selection?             // Häkchen, die während "App entfernen" ruhen
    @Published var exceptions = Exceptions(UserDefaults.standard.stringArray(forKey: "Ausnahmen") ?? [])
    var suppressed: [Suggestion] = []       // Vorschläge, die wegen einer Ausnahme fehlen
    @Published var currentScan: ScanRecord?
    @Published var earlierScans: [ScanRecord] = []  // desselben Ordners, neueste zuerst
    @Published var comparedNumber: Int?
    @Published var changeList: [Change] = []
    @Published var cloudFiles: [Node]?      // nil: noch nicht gesucht
    @Published var searchingCloud = false
    @Published var cloudChoice: Set<Node.ID> = []
    @Published var confirmingCloud = false
    @Published var openTrash: Node?         // Papierkorb eines anderen Benutzers, zum Leeren geöffnet
    @Published var trashChoice: Set<Node.ID> = []
    @Published var confirmingTrash = false
    var trashUser: String?
    @Published var askingOwn = false
    @Published var questions: [Suggestion] = []
    @Published var questionCount = 0
    @Published var buttonReady = true
    var approved: [Suggestion] = []
    @Published var notice: Notice?

    struct Notice { let title: String; let text: String; var locked: [String] = []; var link: URL? }     // locked: im Finder zeigen

    let home = resolved(ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory()) ?? NSHomeDirectory()
    private var installed = InstalledApps()
    private var cancelFlag = CancelFlag()

    init() {
        updateDisk()
        // Leertaste fürs ganze Fenster, egal welcher Bereich gerade den Fokus hat.
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let handled = MainActor.assumeIsolated { self?.handleKey(event) ?? false }
            return handled ? nil : event
        }
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard modifiers.isEmpty, phase == .ready, !confirming, notice == nil,
              let window = event.window, window.identifier?.rawValue.contains(watchWindow) != true, !(window is NSPanel), !(window.firstResponder is NSText) else { return false }
        if handleArrow(event.keyCode) { return true }
        guard event.keyCode == 49, let path = selectedPath else { return false }
        if !event.isARepeat { togglePreview(path) }
        return true
    }

    /// Pfad der ausgewählten Zeile auf der aktuellen Seite.
    private var selectedPath: String? {
        if listing { return listed.first { $0.id == selectedSuggestion }?.path }
        switch page {
        case .folders:
            return activeNode.flatMap { $0.kind == .smallFiles ? nil : $0.path }
        case .category(let category):
            return items(in: category).first { $0.id == selectedSuggestion }?.path
        default:
            return nil
        }
    }

    // MARK: Auswertung

    var categories: [Category] {
        Category.allCases.filter { !items(in: $0).isEmpty }.sorted { size(of: $0) > size(of: $1) }
    }
    var safeSize: Int64 { suggestions.filter(\.safe).reduce(0) { $0 + $1.size } }
    var checkSize: Int64 { suggestions.filter { !$0.safe }.reduce(0) { $0 + $1.size } }

    /// Inhalt des Listenfensters, größte zuerst.
    var listed: [Suggestion] { suggestions.filter { $0.safe == listsSafe }.sorted { $0.size > $1.size } }

    func showList(safe: Bool) {
        selectedSuggestion = nil
        listsSafe = safe
        listing = true
    }

    /// Erst das Listenfenster schließen, dann nachfragen: Zwei Fenster gleichzeitig gehen nicht.
    func askAfterListing() {
        asksAfterListing = true
        listing = false
    }

    func listingClosed() {
        preview = nil
        if asksAfterListing { asksAfterListing = false; askBeforeMoving() }
    }

    func items(in category: Category) -> [Suggestion] { suggestions.filter { $0.category == category } }
    func size(of category: Category) -> Int64 { items(in: category).reduce(0) { $0 + $1.size } }

    func updateDisk() {
        guard let values = try? FileManager.default.attributesOfFileSystem(forPath: home),
              let free = values[.systemFreeSize] as? Int64, let total = values[.systemSize] as? Int64
        else { return }
        disk = (free, total)
    }

    /// Seit dem Scan freigegeben, gehört aber noch zur Messung von damals.
    func noteFreed(_ size: Int64) { movedSize += size }

    /// Belegter Platz, den der Scan nicht gefunden hat.
    var missingSize: Int64? { root.flatMap { space?.missing(found: $0.size + movedSize) } }

    // MARK: Scannen

    /// Scannt einen gewählten Ordner. Bei anderen Benutzern geht das nur mit Admin-Passwort:
    /// Dann wird "Users" gescannt, nach dem Passwort gefragt und der Ordner geöffnet.
    func scanFolder(_ path: String) {
        let path = resolved(path) ?? path
        if otherUser(of: path, home: home) != nil {
            startScan(usersFolder, thenOpen: path)
        } else {
            startScan(path)
        }
    }

    func startScan(_ path: String, thenOpen other: String? = nil) {
        guard phase != .scanning, phase != .moving else { return }
        let before = phase
        phase = .scanning
        progressFiles = 0
        progressPath = ""
        let flag = CancelFlag()
        cancelFlag = flag
        let home = home, fullAccess = hasFullAccess

        Task.detached(priority: .userInitiated) {
            // Sonst bremst macOS den Scan, sobald das Fenster verdeckt ist.
            let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Scan")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            let installed = InstalledApps.load(home: home)
            let rules = Rules(home: home, installed: installed)
            let outcome = Result { () -> (ScanResult, [Suggestion], [String]) in
                let result = try scan(path, isCancelled: { flag.isSet }, progress: { files, current in
                    Task { @MainActor in
                        self.progressFiles = files
                        self.progressPath = current
                    }
                })
                // Andere Benutzer nur über den eigenen Weg mit Einzelrückfrage.
                let suggestions = rules.suggestions(for: result.root).filter { otherUser(of: $0.path, home: home) == nil }
                return (result, suggestions, rules.blockedFolders(in: result.root))
            }
            var record: ScanRecord?
            var earlier: [ScanRecord] = []
            if case .success(let (result, _, _)) = outcome {
                let new = ScanRecord(result.root, fullAccess: fullAccess), history = ScanHistory(home: home)
                earlier = history.records(of: new.root)
                try? history.save(new)
                record = new
            }
            await MainActor.run { [record, earlier] in
                switch outcome {
                case .success(let (result, suggestions, blocked)):
                    self.currentScan = record
                    self.earlierScans = earlier
                    self.comparedNumber = nil
                    self.updateChanges()
                    self.cloudFiles = nil
                    self.cloudChoice = []
                    self.installed = installed
                    self.details = [:]
                    self.sortCache = [:]
                    self.scannedUsers = []
                    self.space = result.root.path == "/" ? SpaceCheck.now() : nil
                    self.movedSize = 0
                    self.selectedNode = nil
                    self.root = result.root
                    self.folder = result.root
                    self.unreadable = result.unreadable
                    self.suggestions = suggestions.filter { !self.exceptions.covers($0.path) }
                    self.suppressed = suggestions.filter { self.exceptions.covers($0.path) }
                    self.blocked = blocked
                    self.marked.clear()
                    self.unlocked = [:]
                    self.parkedMarks = nil
                    self.stopDuplicates()
                    self.duplicates = nil
                    self.page = .overview
                    self.phase = .ready
                    if let other { self.scanOtherUsers(thenOpen: other) }
                case .failure(let error):
                    self.phase = before
                    if !flag.isSet { self.notice = Notice(title: t("Scan nicht möglich"), text: error.localizedDescription) }
                }
                self.updateDisk()
            }
        }
    }

    func cancelScan() { cancelFlag.set() }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = t("Scannen")
        panel.message = t("Wähle einen beliebigen Ordner auf dem Mac oder einem Laufwerk.")
        panel.directoryURL = URL(fileURLWithPath: "/")
        panel.showsHiddenFiles = true
        if panel.runModal() == .OK, let url = panel.url { scanFolder(url.path) }
    }

    // MARK: Ankreuzen und Verschieben

    func setMarked(_ item: Suggestion, _ on: Bool) {
        if on, lockReason(item) != nil { return }
        marked.set(item, on)
    }

    /// Eintrag der Ordneransicht: vorhandener Vorschlag oder eigene Auswahl.
    func selectable(_ node: Node) -> Suggestion {
        let path = node.path
        return suggestions.first { $0.path == path }
            ?? Suggestion(node: node, path: path, category: .own, safe: false, title: node.name,
                          hint: t("Von dir ausgewählt. Prüfe vorher, ob du das noch brauchst."))
    }

    /// Grund, warum man etwas nicht ankreuzen kann, sonst nil.
    func lockReason(_ item: Suggestion) -> String? {
        if item.node.kind == .smallFiles { return t("Erst öffnen, dann einzeln auswählen.") }
        if isUnlocked(item.path) { return nil }
        if marked.covers(item.path) { return t("Der übergeordnete Ordner ist schon ausgewählt.") }
        if let user = otherUser(of: item.path, home: home) {
            if isInOtherTrash(item.path, home: home) { return t("Zum Löschen links „Papierkorb von …“ anklicken.") }
            return scannedUsers.contains(user) ? otherProtection(item.path, user: user)
                : t("Gehört „%1“. Erst links „Andere Benutzer scannen“ anklicken.", user)
        }
        if item.category == .trash { return t("Der Papierkorb wird im Finder geleert.") }
        return item.category == .own ? protectionReason(item.path, home: home) : nil
    }

    /// Kreuzt nur Vorschläge an, die sicher neu erzeugt werden.
    func markSafe(in category: Category? = nil) {
        for item in suggestions where item.safe && (category == nil || item.category == category) {
            marked.set(item, true)
        }
    }

    /// Verschiebt nur, was in den Rückfragen bestätigt wurde.
    func move(_ items: [Suggestion]) {
        guard phase == .ready, !items.isEmpty else { return }
        phase = .moving
        let home = home
        Task {
            var count = 0
            var size: Int64 = 0
            var problems: [String] = []
            var locked: [String] = []
            @MainActor func done(_ item: Suggestion) {
                count += 1
                size += item.size
                movedSize += item.size
                removeFromTree(item.node)
                suggestions.removeAll { relative($0.path, to: item.path) != nil }
            }
            let others = items.filter { otherUser(of: $0.path, home: home) != nil }
            for item in items where otherUser(of: item.path, home: home) == nil {
                busyText = t("Verschiebe %1 …", item.title)
                let free = isUnlocked(item.path)
                let error = await Task.detached { () -> Error? in
                    do { try moveToTrash(item, home: home, unlocked: free); return nil } catch { return error }
                }.value
                if let error {
                    if isPermissionProblem(error) { locked.append(item.path) }
                    problems.append("\(item.title): \(error.localizedDescription)")
                } else {
                    done(item)
                }
            }
            if !others.isEmpty {
                busyText = t("Verschiebe Einträge anderer Benutzer …")
                for (item, answer) in zip(others, await moveOthers(others)) {
                    if answer.isEmpty { done(item) } else { problems.append("\(item.title): \(answer)") }
                }
            }
            marked.clear()
            restoreMarks()
            sortCache = [:]
            showParentIfGone()
            if case .category(let category) = page, self.items(in: category).isEmpty { page = .overview }
            pruneDuplicates()
            phase = .ready
            updateDisk()
            if page == .apps { await loadApps() }
            var text = count == 0 ? t("Nichts verschoben.") : t("%1 verschoben (%2).", count, formatted(size)) + "\n"
                + (others.isEmpty ? t("Der Platz wird erst frei, wenn du den Papierkorb leerst.")
                   : t("Der Platz wird erst frei, wenn jeder Benutzer seinen Papierkorb leert."))
            if !problems.isEmpty { text += "\n\n" + t("Nicht verschoben:") + "\n" + problems.joined(separator: "\n") }
            if !locked.isEmpty { text += "\n\n" + t("Dir fehlen die Rechte. Im Finder kannst du es selbst in den Papierkorb ziehen, er fragt dann nach dem Admin-Passwort.") }
            notice = Notice(title: problems.isEmpty ? t("Fertig") : count == 0 ? t("Nicht möglich") : t("Teilweise fertig"),
                            text: text, locked: locked)
        }
    }

    /// Wurde der geöffnete Ordner selbst verschoben, zurück zum obersten Ordner.
    func showParentIfGone() {
        var node = folder
        while let current = node, current !== root {
            guard let parent = current.parent, parent.children.contains(where: { $0 === current }) else {
                folder = root
                return
            }
            node = parent
        }
    }

    // MARK: Finder und Einstellungen

    /// Vorschau wie im Finder (Quick Look) ein- oder ausschalten.
    func togglePreview(_ path: String?) {
        guard preview == nil, let path else { preview = nil; return }
        if FileManager.default.fileExists(atPath: path) { preview = URL(fileURLWithPath: path) }
    }

    /// Doppelklick: Ordner öffnen, Datei ansehen, kleine Dateien einzeln auflisten.
    func open(_ node: Node) {
        switch node.kind {
        case .folder:
            folder = node
            selectedNode = nil
        case .file: togglePreview(node.path)
        case .smallFiles:
            objectWillChange.send()
            let parent = node.parent
            expandSmallFiles(node)
            if let parent, parent.children.contains(where: { $0 === node }) {
                notice = Notice(title: t("Nicht möglich"), text: t("Die kleinen Dateien in diesem Ordner darf die App nicht einzeln auflisten."))
            }
            if let parent {
                sortCache[parent.id] = nil
                Task { await loadDetails(of: parent) }
            }
        }
    }

    func reveal(_ path: String) { reveal([path]) }

    func reveal(_ paths: [String]) {
        NSWorkspace.shared.activateFileViewerSelecting(paths.map { URL(fileURLWithPath: $0) })
    }

    func copyForAI(_ node: Node, hint: String? = nil) {
        copy(textForAI(node, home: home, installed: installed, hint: hint), for: node)
    }

    /// Alles auf einmal: SSD, Vorschläge und größte Ordner.
    func copyOverviewForAI() {
        guard let root else { return }
        copy(overviewForAI(root, suggestions: suggestions, disk: disk, unreadable: unreadable, home: home,
                           missing: missingSize, system: space?.system), for: root)
    }

    private func copy(_ text: String, for node: Node) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        // Kurz "Kopiert" anzeigen.
        copiedNode = node.id
        Task {
            try? await Task.sleep(for: .seconds(2))
            if copiedNode == node.id { copiedNode = nil }
        }
    }

    /// Alle Ansichten neu zeichnen. Menüs von macOS selbst wechseln erst beim nächsten Start.
    func chooseLanguage(_ code: String?) {
        objectWillChange.send()
        Language.choose(code)
    }

    /// macOS lässt nur Apps mit Festplattenvollzugriff diese Datei lesen. Es erscheint keine Rückfrage.
    var hasFullAccess: Bool {
        let file = Darwin.open(home + "/Library/Application Support/com.apple.TCC/TCC.db", O_RDONLY | O_CLOEXEC)
        if file >= 0 { close(file) }
        return file >= 0
    }

    func openDiskUtility() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Disk Utility.app"))
    }

    func openPrivacySettings() {
        let address = "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
        if let url = URL(string: address) { NSWorkspace.shared.open(url) }
    }

    func shortPath(_ path: String) -> String {
        guard let rest = relative(path, to: home) else { return path }
        return rest.isEmpty ? "~" : "~/" + rest
    }
}
