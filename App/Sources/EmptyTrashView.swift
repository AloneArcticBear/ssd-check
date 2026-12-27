//claude
import SwiftUI

/// Papierkorb eines anderen Benutzers: auswählen, bestätigen, endgültig löschen.
extension AppModel {
    /// Gescannter, nicht leerer Papierkorb dieses Benutzers.
    func trashFolder(of user: String) -> Node? {
        guard scannedUsers.contains(user), let usersNode,
              let trash = findNode(usersFolder + "/" + user + "/.Trash", in: usersNode), !trash.children.isEmpty else { return nil }
        return trash
    }

    func showTrash(of user: String) {
        guard phase == .ready, let trash = trashFolder(of: user) else { return }
        trashChoice = []
        trashUser = user
        openTrash = trash
    }

    func emptyTrash(_ nodes: [Node]) {
        guard phase == .ready, let user = trashUser, !nodes.isEmpty, let program = Bundle.main.executablePath else { return }
        openTrash = nil
        phase = .moving
        busyText = t("Lösche im Papierkorb von „%1“ …", user)
        let items = nodes.map { AdminItem(path: $0.path, inode: $0.inode, isFolder: $0.kind == .folder) }
        Task {
            let answers = await askAdmin(program, "--admin-empty-trash", items,
                                         prompt: t("SSD-Check möchte im Papierkorb von „%1“ endgültig löschen: %2.", user,
                                                   items.count == 1 ? t("1 Eintrag") : t("%1 Einträge", items.count)))
            var count = 0
            var size: Int64 = 0
            var problems: [String] = []
            for (node, answer) in zip(nodes, answers) {
                if answer.isEmpty {
                    count += 1
                    size += node.size
                    marked.set(selectable(node), false)
                    removeFromTree(node)
                } else {
                    problems.append("\(node.name): \(answer)")
                }
            }
            sortCache = [:]
            showParentIfGone()
            phase = .ready
            updateDisk()
            if space != nil { space = SpaceCheck.now() }
            var text = count == 0 ? t("Nichts gelöscht.") : t("%1 endgültig gelöscht (%2).", count, formatted(size)) + "\n"
                + t("Schnappschüsse von Time Machine können den Platz noch etwa einen Tag belegen.")
            if !problems.isEmpty { text += "\n\n" + t("Nicht gelöscht:") + "\n" + problems.joined(separator: "\n") }
            notice = Notice(title: problems.isEmpty ? t("Fertig") : count == 0 ? t("Nicht möglich") : t("Teilweise fertig"), text: text)
        }
    }
}

struct EmptyTrashSheet: View {
    @EnvironmentObject var model: AppModel
    let trash: Node

    var body: some View {
        let user = model.trashUser ?? ""
        let items = trash.children.filter { $0.kind != .smallFiles }
        let small = trash.children.first { $0.kind == .smallFiles }
        let chosen = items.filter { model.trashChoice.contains($0.id) }
        let size = chosen.reduce(Int64(0)) { $0 + $1.size }
        VStack(alignment: .leading, spacing: 12) {
            Text(t("Papierkorb von „%1“", user)).font(.title2.bold())
            Text(t("Was du hier löschst, ist sofort weg und kann nicht zurückgeholt werden. Lösche nur, was dir gehört."))
                .foregroundStyle(.secondary)
            List(items) { node in
                HStack {
                    Toggle(isOn: Binding(get: { model.trashChoice.contains(node.id) }, set: { on in
                        if on { model.trashChoice.insert(node.id) } else { model.trashChoice.remove(node.id) }
                    })) {
                        HStack {
                            NodeSymbol(node: node)
                            Text(node.label).lineLimit(1).truncationMode(.middle)
                        }
                    }
                    Spacer()
                    Text(formatted(node.size)).monospacedDigit().foregroundStyle(.secondary)
                }
                .accessibilityLabel(node.label)
            }
            if let small {
                Text(t("Bleibt liegen: %1 (%2). Die löscht du im Finder des anderen Kontos.", small.label, formatted(small.size)))
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button(t("Abbrechen")) { model.openTrash = nil }.keyboardShortcut(.cancelAction)
                Button(chosen.count == items.count ? t("Nichts auswählen") : t("Alles auswählen")) {
                    model.trashChoice = chosen.count == items.count ? [] : Set(items.map(\.id))
                }
                .disabled(items.isEmpty)
                Spacer()
                Button(t("Endgültig löschen (%1) …", formatted(size)), role: .destructive) { model.confirmingTrash = true }
                    .disabled(chosen.isEmpty)
            }
        }
        .padding(20).frame(width: 600, height: 460)
        .alert(t("%1 endgültig löschen?", chosen.count == 1 ? chosen[0].name : t("%1 Einträge", chosen.count)),
               isPresented: $model.confirmingTrash) {
            Button(t("Abbrechen"), role: .cancel) {}
            Button(t("Endgültig löschen"), role: .destructive) { model.emptyTrash(chosen) }
        } message: {
            Text(t("%1 im Papierkorb von „%2“. Das kann nicht rückgängig gemacht werden. Danach fragt macOS nach deinem Admin-Passwort.", formatted(size), user))
        }
    }
}
