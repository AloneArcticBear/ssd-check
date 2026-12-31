//claude
import SwiftUI

struct DuplicateGroup: Identifiable {
    struct Entry: Identifiable {
        let node: Node, path: String, copy: Copy
        var id: Node.ID { node.id }
    }
    let id = UUID()
    var entries: [Entry]        // älteste zuerst
    var size: Int64 { entries.first?.node.size ?? 0 }
    /// Platz, der frei wird, wenn nur eine Kopie bleibt.
    var gain: Int64 { size * Int64(max(0, separateCopies(entries.map(\.copy)) - 1)) }
}

extension AppModel {
    func searchDuplicates() {
        guard phase == .ready, !searchingDuplicates, let root else { return }
        searchingDuplicates = true
        duplicateProgress = 0
        let flag = CancelFlag()
        duplicateFlag = flag
        let nodes = duplicateCandidates(root, home: home, exceptions: exceptions)
        let paths = nodes.map(\.path)
        Task {
            let found = await Task.detached(priority: .userInitiated) { () -> [[Copy]] in
                let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Kopien suchen")
                defer { ProcessInfo.processInfo.endActivity(activity) }
                var last = 0.0
                return findDuplicates(paths, isCancelled: { flag.isSet }) { done, total in
                    let now = ProcessInfo.processInfo.systemUptime
                    guard now - last > 0.15 else { return }
                    last = now
                    let part = total > 0 ? min(1, Double(done) / Double(total)) : 0
                    Task { @MainActor in if !flag.isSet { self.duplicateProgress = part } }
                }
            }.value
            guard flag === duplicateFlag else { return }    // inzwischen läuft eine neue Suche
            searchingDuplicates = false
            guard !flag.isSet, root === self.root else { return }
            duplicates = found.map { copies in
                DuplicateGroup(entries: copies.sorted { $0.modified < $1.modified }
                    .map { .init(node: nodes[$0.index], path: paths[$0.index], copy: $0) })
            }.sorted { ($0.gain, $0.size) > ($1.gain, $1.size) }
            pruneDuplicates()
            for path in exceptions.paths { exclude(path) }     // während der Suche dazugekommen
        }
    }

    func stopDuplicates() {
        duplicateFlag.set()
        searchingDuplicates = false
    }

    /// Nach dem Verschieben: Was nicht mehr im Scan steht, gehört nicht mehr in die Liste.
    func pruneDuplicates() {
        guard let root, let groups = duplicates else { return }
        duplicates = groups.compactMap { group in
            var group = group
            group.entries.removeAll { findNode($0.path, in: root) !== $0.node }
            return group.entries.count > 1 ? group : nil
        }
    }

    private func isMarked(_ path: String) -> Bool { marked.contains(path) || marked.covers(path) }

    /// Die letzte nicht angekreuzte Kopie bleibt, damit nie alle verschwinden.
    func isLastCopy(_ entry: DuplicateGroup.Entry, in group: DuplicateGroup) -> Bool {
        !isMarked(entry.path) && group.entries.allSatisfy { $0.id == entry.id || isMarked($0.path) }
    }

    /// Kreuzt alle Kopien außer einer an.
    func keepOnly(_ kept: DuplicateGroup.Entry, in group: DuplicateGroup) {
        // Liegt die Kopie in einem angekreuzten Ordner, ginge sie mit verloren.
        if marked.covers(kept.path) {
            notice = Notice(title: t("Nicht möglich"), text: t("Diese Kopie liegt in einem angekreuzten Ordner. Nimm dort erst das Häkchen weg."))
            return
        }
        setMarked(selectable(kept.node), false)
        for entry in group.entries where entry.id != kept.id { setMarked(selectable(entry.node), true) }
    }
}

struct DuplicatesPage: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    if let groups = model.duplicates {
                        Text(groups.isEmpty ? t("Keine doppelten Dateien gefunden.")
                             : t("%1 Dateien gibt es mehrfach. Frei würden %2.", groups.count, formatted(groups.reduce(0) { $0 + $1.gain }))).bold()
                    } else {
                        Text(t("Findet Dateien ab 1 MB mit genau gleichem Inhalt.")).bold()
                    }
                    Text(t("Durchsucht deine eigenen Ordner aus dem letzten Scan, ohne Library und versteckte Ordner."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if model.searchingDuplicates {
                    ProgressView(value: model.duplicateProgress).frame(width: 140)
                    Button(t("Abbrechen")) { model.stopDuplicates() }
                } else {
                    Button(model.duplicates == nil ? t("Kopien suchen") : t("Erneut suchen")) { model.searchDuplicates() }
                }
            }
            .padding(12)
            Divider()
            List(model.duplicates ?? []) { group in
                Section {
                    ForEach(group.entries) { entry in row(entry, group) }
                } header: {
                    HStack {
                        Text(group.entries[0].node.name).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(group.gain > 0 ? t("je %1, frei würden %2", formatted(group.size), formatted(group.gain))
                             : t("je %1, teilen sich den Platz", formatted(group.size)))
                    }
                }
            }
            .id(model.duplicates?.count)    // sonst behält die Liste falsche Zeilenhöhen
        }
        .navigationTitle(t("Doppelte Dateien"))
    }

    private func row(_ entry: DuplicateGroup.Entry, _ group: DuplicateGroup) -> some View {
        HStack(spacing: 10) {
            if model.isLastCopy(entry, in: group) {
                Image(systemName: "checkmark.shield").foregroundStyle(.green).frame(width: 16)
                    .help(t("Diese Kopie bleibt, sonst wären alle weg.")).accessibilityLabel(t("Diese Kopie bleibt, sonst wären alle weg."))
            } else {
                MarkBox(item: model.selectable(entry.node))
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(model.shortPath(entry.path)).lineLimit(1).truncationMode(.middle).help(entry.path)
                Text(t("Geändert: %1", localDate(Date(timeIntervalSince1970: entry.copy.modified), .abbreviated))
                     + (group.entries.contains { $0.id != entry.id && $0.copy.clone != nil && $0.copy.clone == entry.copy.clone }
                        ? ", " + t("teilt sich den Platz mit einer anderen Kopie") : ""))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button(t("Nur diese behalten")) { model.keepOnly(entry, in: group) }.buttonStyle(.link)
            Button { model.reveal(entry.path) } label: { Image(systemName: "magnifyingglass") }
                .buttonStyle(.borderless).help(t("Im Finder zeigen"))
        }
        .frame(minHeight: 34)
        .contextMenu {
            Button(t("Im Finder zeigen")) { model.reveal(entry.path) }
            Menu(t("Nie vorschlagen")) {
                ForEach(model.exceptionChoices(entry.path), id: \.self) { path in Button(model.shortPath(path)) { model.exclude(path) } }
            }
        }
    }
}
