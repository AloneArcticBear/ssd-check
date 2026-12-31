//claude
import SwiftUI

/// Eine App mit allem, was dazugehört.
struct AppRemoval: Identifiable {
    let app: InstalledApp
    var items: [Suggestion]
    var sure: Set<UUID>         // Kennung passt eindeutig
    var id: String { app.path }
}

extension AppModel {
    func loadApps() async {
        let folders = ["/Applications", home + "/Applications"]
        apps = await Task.detached { removableApps(in: folders) }.value
    }

    func appSize(_ app: InstalledApp) -> Int64? { root.flatMap { findNode(app.path, in: $0)?.size } }

    /// Sucht die Dateien der App und misst, was nicht im letzten Scan steht.
    func openRemoval(_ app: InstalledApp) {
        guard phase == .ready, !loadingRemoval else { return }
        loadingRemoval = true
        let home = home, all = apps
        Task {
            let files = await Task.detached { [AppFile(path: app.path, sure: true)] + filesOf(app, home: home, all: all) }.value
            var items: [Suggestion] = []
            var sure = Set<UUID>()
            for file in files {
                var node = root.flatMap { findNode(file.path, in: $0) }
                if node == nil { node = await Task.detached { measured(file.path) }.value }
                guard let node, node.kind != .smallFiles else { continue }
                let isApp = file.path == app.path
                let item = Suggestion(node: node, path: file.path, category: isApp ? .apps : .appData, safe: false,
                                      title: (file.path as NSString).lastPathComponent,
                                      hint: isApp ? t("Das Programm selbst.") : file.sure ? t("Gehört eindeutig zu dieser App.")
                                          : t("Nur der Name passt oder eine zweite App nutzt es mit. Vorher hineinsehen."))
                items.append(item)
                if file.sure { sure.insert(item.id) }
            }
            loadingRemoval = false
            guard phase == .ready, !items.isEmpty else { return }
            removalChoice = sure
            removalConfirmed = false
            removalRuns = isRunning(app)
            removal = AppRemoval(app: app, items: items, sure: sure)
        }
    }

    /// Erst das Fenster schließen, dann die normale Rückfrage vor dem Papierkorb.
    func confirmRemoval() {
        guard let removal else { return }
        // Seit dem Öffnen gestartet? Sonst würden nur die Daten verschwinden.
        removalRuns = isRunning(removal.app)
        if removalRuns { return }
        parkedMarks = marked
        marked.clear()
        for item in removal.items where removalChoice.contains(item.id) { marked.set(item, true) }
        removalConfirmed = true
        self.removal = nil
    }

    private func isRunning(_ app: InstalledApp) -> Bool {
        (try? runningPrograms())?.contains { $0.hasPrefix(app.path + "/") } ?? true
    }

    /// Häkchen von vorher wieder setzen, soweit es die Einträge noch gibt.
    func restoreMarks() {
        guard let parked = parkedMarks, let root else { return }
        parkedMarks = nil
        marked.clear()
        for item in parked.sorted where findNode(item.path, in: root) === item.node { marked.set(item, true) }
    }

    func removalClosed() {
        if removalConfirmed { removalConfirmed = false; askBeforeMoving() }
    }
}

/// Größe eines Eintrags, der nicht im letzten Scan vorkam.
func measured(_ path: String) -> Node? {
    var status = stat()
    guard lstat(path, &status) == 0 else { return nil }
    if status.st_mode & S_IFMT == S_IFDIR { return try? scan(path).root }
    guard status.st_mode & S_IFMT == S_IFREG else { return nil }
    let node = Node(name: path, kind: .file, parent: nil, size: Int64(status.st_blocks) * 512)
    node.inode = UInt64(status.st_ino)
    return node
}

struct AppsPage: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let search = model.appSearch.lowercased()
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("Entfernt eine App samt Einstellungen, Caches und Daten.")).bold()
                    Text(t("Hat eine App einen eigenen Deinstaller, nimm lieber den.")).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if model.loadingRemoval { ProgressView().controlSize(.small) }
                TextField(t("Suchen"), text: $model.appSearch).textFieldStyle(.roundedBorder).frame(width: 180)
            }
            .padding(12)
            Divider()
            List(model.apps.filter { search.isEmpty || $0.name.lowercased().contains(search) }) { app in
                HStack(spacing: 10) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 26, height: 26)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(app.name)
                        Text(model.shortPath(app.path)).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    if let size = model.appSize(app) { Text(formatted(size)).monospacedDigit().foregroundStyle(.secondary) }
                    Button(t("Entfernen …")) { model.openRemoval(app) }.disabled(model.loadingRemoval)
                        .accessibilityLabel(t("%1 entfernen …", app.name))
                }
                .padding(.vertical, 2)
            }
        }
        .task { await model.loadApps() }
        .navigationTitle(t("Apps entfernen"))
    }
}

struct RemovalSheet: View {
    @EnvironmentObject var model: AppModel
    let removal: AppRemoval

    var body: some View {
        let chosen = removal.items.filter { model.removalChoice.contains($0.id) }
        VStack(alignment: .leading, spacing: 12) {
            Text(t("%1 entfernen", removal.app.name)).font(.title2.bold())
            if model.removalRuns {
                Label(t("Die App läuft gerade. Beende sie und öffne dieses Fenster noch einmal."), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
            } else if access(removal.app.path, W_OK) != 0 {
                Label(t("Für die App selbst fehlen dir die Rechte. Ziehe sie im Finder in den Papierkorb, bevor du ihre Daten entfernst."), systemImage: "lock")
                    .foregroundStyle(.orange)
            } else {
                Text(t("Mit den Daten verschwinden auch Einstellungen, Anmeldungen und in der App gespeicherte Dateien.")).foregroundStyle(.secondary)
            }
            List(removal.items) { item in
                HStack(spacing: 10) {
                    Toggle(item.title, isOn: Binding(get: { model.removalChoice.contains(item.id) }, set: { on in
                        if on { model.removalChoice.insert(item.id) } else { model.removalChoice.remove(item.id) }
                    })).toggleStyle(.checkbox).labelsHidden()
                    NodeSymbol(node: item.node)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(model.shortPath(item.path)).lineLimit(1).truncationMode(.middle).help(item.path)
                        Text(item.hint).font(.caption).foregroundStyle(removal.sure.contains(item.id) ? Color.secondary : .orange)
                    }
                    Spacer()
                    Text(formatted(item.size)).monospacedDigit().foregroundStyle(.secondary)
                    Button { model.reveal(item.path) } label: { Image(systemName: "magnifyingglass") }
                        .buttonStyle(.borderless).help(t("Im Finder zeigen"))
                }
            }
            HStack {
                Button(t("Abbrechen")) { model.removal = nil }.keyboardShortcut(.cancelAction)
                Spacer()
                Text(formatted(chosen.reduce(0) { $0 + $1.size })).monospacedDigit().foregroundStyle(.secondary)
                Button(t("In den Papierkorb …")) { model.confirmRemoval() }
                    .disabled(chosen.isEmpty || model.removalRuns)
            }
        }
        .padding(20).frame(width: 680, height: 480)
    }
}
