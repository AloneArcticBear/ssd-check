//claude
import SwiftUI

extension AppModel {
    /// Der Scan, mit dem verglichen wird: gewählt oder der letzte davor.
    var comparedScan: ScanRecord? { earlierScans.first { $0.number == comparedNumber } ?? earlierScans.first }

    func updateChanges() {
        guard let old = comparedScan, let new = currentScan else { changeList = []; return }
        changeList = changes(from: old, to: new)
    }

    func showInFolders(_ path: String) {
        guard let root, let node = findNode(path, in: root), node.kind == .folder else { return }
        folder = node
        selectedNode = nil
        page = .folders
    }

    func clearHistory() {
        ScanHistory(home: home).clear()
        earlierScans = []
        updateChanges()
    }
}

struct ChangesPage: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let old = model.comparedScan, let new = model.currentScan {
                let delta = new.total - old.total
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(delta >= 0 ? t("%1 mehr als damals", formatted(delta)) : t("%1 weniger als damals", formatted(-delta))).font(.title2.bold())
                        Text(t("Zeigt Ordner, die sich um mindestens 20 MB verändert haben.")).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Picker(t("Vergleichen mit"), selection: Binding(get: { old.number }, set: { model.comparedNumber = $0; model.updateChanges() })) {
                        ForEach(model.earlierScans) { Text(localDate($0.date, .abbreviated)).tag($0.number) }
                    }
                    .fixedSize()
                }
                .padding(16)
                if old.fullAccess != new.fullAccess {
                    Label(t("Einer der beiden Scans lief ohne Festplattenvollzugriff. Ein Teil des Unterschieds kommt nur daher."), systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(.orange).padding(.horizontal, 16).padding(.bottom, 10)
                }
                Divider()
                if model.changeList.isEmpty {
                    Text(t("Kein Ordner hat sich nennenswert verändert.")).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(model.changeList) { change in row(change) }.id(old.number)
                }
                Divider()
                HStack {
                    Text(t("Gespeichert werden nur Ordnernamen und Größen, nur auf diesem Mac.")).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button(t("Verlauf löschen")) { model.clearHistory() }.buttonStyle(.link)
                }
                .padding(.horizontal, 16).padding(.vertical, 6)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "chart.line.uptrend.xyaxis").font(.largeTitle).foregroundStyle(.secondary)
                    Text(t("Noch kein Vergleich möglich")).font(.title3.bold())
                    Text(t("Dieser Scan ist gespeichert. Scannst du denselben Ordner später noch einmal, siehst du hier, was gewachsen ist."))
                        .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(t("Veränderungen"))
    }

    private func row(_ change: Change) -> some View {
        HStack(spacing: 10) {
            Image(systemName: change.delta > 0 ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                .foregroundStyle(change.delta > 0 ? .orange : .green)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.shortPath(change.path)).lineLimit(1).truncationMode(.middle).help(change.path)
                Text((change.partly ? t("Übriger Inhalt neben den anderen Einträgen hier") + ", " : "")
                     + (change.before == 0 ? t("neu") : change.now == 0 ? t("weg oder fast leer")
                        : t("vorher %1, jetzt %2", formatted(change.before), formatted(change.now))))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text((change.delta > 0 ? "+" : "−") + formatted(abs(change.delta))).monospacedDigit().bold()
            Button(t("Öffnen")) { model.showInFolders(change.path) }.disabled(change.now == 0)
        }
        .frame(minHeight: 34)
    }
}
