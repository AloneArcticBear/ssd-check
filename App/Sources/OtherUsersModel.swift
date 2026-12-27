//claude
import SwiftUI

/// Andere Benutzer: scannen, einzeln nachfragen, verschieben.
extension AppModel {
    var usersNode: Node? { root.flatMap { findNode(usersFolder, in: $0) } }

    /// Nach dem Scan wird der gewünschte Ordner geöffnet, sonst "Users".
    func scanOtherUsers(thenOpen wanted: String? = nil) {
        let names = otherUsers(home: home)
        guard phase == .ready, usersNode != nil, !names.isEmpty, let program = Bundle.main.executablePath else { return }
        phase = .moving
        busyText = t("Scanne %1 …", names.joined(separator: ", "))
        Task {
            let outcome = await Task.detached { () -> Result<AdminScan, Error> in
                Result {
                    let data = try runAsAdmin([program, "--admin-scan"] + names,
                                              prompt: t("SSD-Check möchte die Ordner anderer Benutzer lesen: %1.", names.joined(separator: ", ")))
                    return try JSONDecoder().decode(AdminScan.self, from: data)
                }
            }.value
            phase = .ready
            switch outcome {
            case .success(let result):
                guard let usersNode else { return }
                // Vorher gesperrte Ordner dieser Benutzer sind jetzt neu gezählt.
                let before = usersNode.children.filter { names.contains($0.name) }.reduce(0) { $0 + unreadableFolders(in: $1) }
                unreadable = max(0, unreadable - before) + result.unreadable
                graft(result, into: usersNode)
                marked.clear()
                sortCache = [:]
                details = [:]
                scannedUsers = Set(names)
                selectedNode = nil
                let node = wanted.flatMap { findNode($0, in: usersNode) }
                folder = node?.kind == .folder ? node : usersNode
                page = .folders
                if result.unreadable > 0, !hasFullAccess {
                    notice = Notice(title: t("Nicht alles lesbar"),
                                    text: t("%1 Ordner und Dateien blieben gesperrt. Dafür braucht SSD-Check Festplattenvollzugriff in den Systemeinstellungen.", result.unreadable))
                }
            case .failure(let error):
                if !(error is AdminCancelled) { notice = Notice(title: t("Scan nicht möglich"), text: error.localizedDescription) }
            }
        }
    }

    // MARK: Rückfragen

    var ownMarked: [Suggestion] { marked.sorted.filter { otherUser(of: $0.path, home: home) == nil } }

    /// Eigene Dateien gemeinsam bestätigen, danach jede fremde einzeln.
    func askBeforeMoving() {
        approved = []
        questions = marked.sorted.filter { otherUser(of: $0.path, home: home) != nil }
        questionCount = questions.count
        askingOwn = !ownMarked.isEmpty
        confirming = true
        pauseButton()
    }

    func answerOwn() {
        approved = ownMarked
        askingOwn = false
        nextQuestion()
    }

    func answerQuestion(_ yes: Bool) {
        guard !questions.isEmpty else { return }
        let item = questions.removeFirst()
        if yes { approved.append(item) }
        nextQuestion()
    }

    private func nextQuestion() {
        if questions.isEmpty { confirming = false; move(approved) } else { pauseButton() }
    }

    /// Kurze Sperre, damit ein Doppelklick nicht gleich die nächste Frage bestätigt.
    func pauseButton() {
        buttonReady = false
        Task {
            try? await Task.sleep(for: .milliseconds(700))
            buttonReady = true
        }
    }

    /// Verschiebt bestätigte Einträge anderer Benutzer. Liefert je Eintrag "" oder den Grund.
    func moveOthers(_ items: [Suggestion]) async -> [String] {
        guard let program = Bundle.main.executablePath else { return items.map { _ in t("Programm nicht gefunden.") } }
        let request = items.map { AdminItem(path: $0.path, inode: $0.node.inode, isFolder: $0.node.kind == .folder, unlocked: isUnlocked($0.path)) }
        return await askAdmin(program, "--admin-trash", request,
                              prompt: t("SSD-Check möchte bei anderen Benutzern %1 in deren Papierkorb legen.", request.count == 1 ? t("1 Eintrag") : t("%1 Einträge", request.count)))
    }

    /// Schickt Einträge an den Teil mit Admin-Rechten. Liefert je Eintrag "" oder den Grund.
    func askAdmin(_ program: String, _ command: String, _ request: [AdminItem], prompt: String) async -> [String] {
        await Task.detached { () -> [String] in
            do {
                let list = try JSONEncoder().encode(request).base64EncodedString()
                let data = try runAsAdmin([program, command, list, Language.current], prompt: prompt)
                let answers = try JSONDecoder().decode([String].self, from: data)
                guard answers.count == request.count else { throw TrashProblem(t("Unklare Antwort. Bitte neu scannen.")) }
                return answers
            } catch {
                let reason = error is AdminCancelled ? t("Passwortabfrage abgebrochen.") : error.localizedDescription
                return request.map { _ in reason }
            }
        }.value
    }
}

/// Rückfrage für genau einen Eintrag eines anderen Benutzers.
struct OtherUserQuestion: View {
    @EnvironmentObject var model: AppModel
    let item: Suggestion

    var body: some View {
        let user = otherUser(of: item.path, home: model.home) ?? ""
        VStack(alignment: .leading, spacing: 12) {
            Text(t("Von „%1“ in den Papierkorb legen?", user)).font(.title2.bold())
            if model.questionCount > 1 {
                Text(t("Frage %1 von %2", model.questionCount - model.questions.count + 1, model.questionCount)).foregroundStyle(.secondary)
            }
            HStack(alignment: .top) {
                NodeSymbol(node: item.node)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.node.label).font(.headline)
                    Text(item.path).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                }
                Spacer()
                Text(formatted(item.size)).monospacedDigit()
            }
            .padding(12).background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
            if let reason = model.unlocked[item.path] {
                Text(t("Von dir freigeschaltet. Grund der Sperre: %1", reason)).foregroundStyle(.red)
            }
            Text(t("Das gehört nicht dir. Es kommt in den Papierkorb von „%1“ und kann dort zurückgeholt werden. Platz wird erst frei, wenn „%1“ den Papierkorb leert.", user))
                .foregroundStyle(.secondary)
            Spacer()
            HStack {
                Button(t("Alles abbrechen")) { model.confirming = false }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(t("Behalten")) { model.answerQuestion(false) }.disabled(!model.buttonReady)
                Button(t("In den Papierkorb legen"), role: .destructive) { model.answerQuestion(true) }.disabled(!model.buttonReady)
            }
        }
        .padding(20).frame(width: 600, height: 440)
    }
}
