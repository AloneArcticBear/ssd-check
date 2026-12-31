//claude
import SwiftUI

extension AppModel {
    func exclude(_ path: String) {
        exceptions.add(path)
        saveExceptions()
        suppressed += suggestions.filter { exceptions.covers($0.path) }
        suggestions.removeAll { exceptions.covers($0.path) }
        for item in marked.sorted where exceptions.covers(item.path) { marked.set(item, false) }
        duplicates = duplicates?.compactMap { group in
            var group = group
            group.entries.removeAll { exceptions.covers($0.path) }
            return group.entries.count > 1 ? group : nil
        }
        if case .category(let category) = page, items(in: category).isEmpty { page = .overview }
    }

    func allowAgain(_ path: String) {
        exceptions.remove(path)
        saveExceptions()
        let back = suppressed.filter { item in !exceptions.covers(item.path) && root.map { findNode(item.path, in: $0) === item.node } == true }
        suppressed.removeAll { !exceptions.covers($0.path) }
        suggestions = (suggestions + back).sorted { ($0.safe ? 0 : 1, -$0.size) < ($1.safe ? 0 : 1, -$1.size) }
        if !searchingDuplicates { duplicates = nil }    // neu suchen, die Ausnahme fehlte
    }

    private func saveExceptions() { UserDefaults.standard.set(exceptions.paths, forKey: "Ausnahmen") }

    func chooseException() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.prompt = t("Nie vorschlagen")
        panel.directoryURL = URL(fileURLWithPath: home)
        if panel.runModal() == .OK, let url = panel.url { exclude(resolved(url.path) ?? url.path) }
    }

    /// Der Eintrag selbst und seine Ordner bis unter den Benutzerordner.
    func exceptionChoices(_ path: String) -> [String] {
        var choices = [path]
        while let last = choices.last, let rest = relative(last, to: home), rest.contains("/"), choices.count < 5 {
            choices.append((last as NSString).deletingLastPathComponent)
        }
        return choices
    }
}

struct ExceptionsPage: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("Was hier steht, schlägt SSD-Check nie zum Löschen vor.")).bold()
                    Text(t("Es taucht auch nicht bei doppelten Dateien auf. Gescannt und angezeigt wird es weiter."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(t("Hinzufügen …")) { model.chooseException() }
            }
            .padding(12)
            Divider()
            if model.exceptions.paths.isEmpty {
                Text(t("Noch keine Ausnahmen. Am schnellsten geht es bei einem Vorschlag mit dem durchgestrichenen Auge."))
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(model.exceptions.paths, id: \.self) { path in
                    HStack {
                        Image(systemName: "eye.slash").foregroundStyle(.secondary)
                        Text(model.shortPath(path)).lineLimit(1).truncationMode(.middle).help(path)
                        Spacer()
                        Button(t("Wieder vorschlagen")) { model.allowAgain(path) }
                    }
                }
            }
        }
        .navigationTitle(t("Ausnahmen"))
    }
}
