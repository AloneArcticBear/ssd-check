//claude
import SwiftUI

extension AppModel {
    func searchCloud() {
        guard phase == .ready, !searchingCloud, let root else { return }
        searchingCloud = true
        let nodes = cloudCandidates(root, home: home), paths = nodes.map(\.path)
        Task {
            let safe = await Task.detached { paths.indices.filter { isSafeToEvict(paths[$0]) } }.value
            searchingCloud = false
            guard root === self.root else { return }
            cloudFiles = safe.map { nodes[$0] }.sorted { $0.size > $1.size }
            cloudChoice = []
        }
    }

    var chosenCloudFiles: [Node] { (cloudFiles ?? []).filter { cloudChoice.contains($0.id) } }

    func evictChosen() {
        let nodes = chosenCloudFiles
        guard phase == .ready, !nodes.isEmpty else { return }
        phase = .moving
        busyText = t("Lagere nach iCloud aus …")
        Task {
            var size: Int64 = 0, count = 0
            var problems: [String] = []
            for node in nodes {
                let path = node.path
                let error = await Task.detached { () -> Error? in do { try evict(path); return nil } catch { return error } }.value
                if let error { problems.append("\(node.name): \(error.localizedDescription)"); continue }
                size += node.size
                count += 1
                noteFreed(node.size)
                marked.set(selectable(node), false)
                suggestions.removeAll { $0.path == path }
                shrinkInTree(node)
                cloudFiles?.removeAll { $0 === node }
            }
            cloudChoice = []
            sortCache = [:]
            phase = .ready
            updateDisk()
            var text = t("%1 ausgelagert (%2). In iCloud sind die Dateien weiter da und laden beim Öffnen wieder.", count, formatted(size))
            if !problems.isEmpty { text += "\n\n" + t("Nicht ausgelagert:") + "\n" + problems.joined(separator: "\n") }
            notice = Notice(title: problems.isEmpty ? t("Fertig") : count == 0 ? t("Nicht möglich") : t("Teilweise fertig"), text: text)
        }
    }
}

struct CloudPage: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let files = model.cloudFiles ?? []
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("Entfernt große Dateien nur von diesem Mac. In iCloud bleiben sie.")).bold()
                    Text(t("Zum Öffnen brauchst du danach Internet. Gezeigt werden nur vollständig hochgeladene Dateien ab 10 MB aus dem letzten Scan."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if model.searchingCloud { ProgressView().controlSize(.small) }
                Button(t("Aktualisieren")) { model.searchCloud() }.disabled(model.searchingCloud)
            }
            .padding(12)
            Divider()
            if files.isEmpty {
                Text(model.cloudFiles == nil ? t("Suche läuft …") : t("Keine passenden Dateien. Entweder nutzt du iCloud Drive nicht oder alles Große ist schon ausgelagert."))
                    .foregroundStyle(.secondary).multilineTextAlignment(.center).padding().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(files) { node in
                    HStack(spacing: 10) {
                        Toggle(node.name, isOn: Binding(get: { model.cloudChoice.contains(node.id) }, set: { on in
                            if on { model.cloudChoice.insert(node.id) } else { model.cloudChoice.remove(node.id) }
                        })).toggleStyle(.checkbox).labelsHidden()
                        VStack(alignment: .leading, spacing: 1) {
                            Text(node.name).lineLimit(1).truncationMode(.middle)
                            Text(model.shortPath(node.path)).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        Text(formatted(node.size)).monospacedDigit()
                        Button { model.reveal(node.path) } label: { Image(systemName: "magnifyingglass") }
                            .buttonStyle(.borderless).help(t("Im Finder zeigen"))
                    }
                    .frame(minHeight: 34)
                }
                Divider()
                HStack {
                    let chosen = model.chosenCloudFiles
                    Button(chosen.count == files.count ? t("Auswahl aufheben") : t("Alle auswählen")) {
                        model.cloudChoice = chosen.count == files.count ? [] : Set(files.map(\.id))
                    }
                    Spacer()
                    Button(t("Vom Mac entfernen (%1) …", formatted(chosen.reduce(0) { $0 + $1.size }))) { model.confirmingCloud = true }
                        .disabled(chosen.isEmpty)
                }
                .padding(12)
            }
        }
        .alert(t("Diese Dateien vom Mac entfernen?"), isPresented: $model.confirmingCloud) {
            Button(t("Abbrechen"), role: .cancel) {}
            Button(t("Vom Mac entfernen")) { model.evictChosen() }
        } message: {
            Text(t("Dateien: %1 (%2). Sie bleiben in iCloud und auf deinen anderen Geräten.", model.chosenCloudFiles.count,
                   formatted(model.chosenCloudFiles.reduce(0) { $0 + $1.size })))
        }
        .task { if model.cloudFiles == nil { model.searchCloud() } }
        .navigationTitle(t("Nach iCloud auslagern"))
    }
}
