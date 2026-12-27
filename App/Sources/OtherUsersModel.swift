//claude
import SwiftUI

/// Andere Benutzer: scannen, einzeln nachfragen, verschieben.
extension AppModel {
    var usersNode: Node? { root.flatMap { findNode(usersFolder, in: $0) } }

    func scanOtherUsers() {
        let names = otherUsers(home: home)
        guard phase == .ready, usersNode != nil, !names.isEmpty, let program = Bundle.main.executablePath else { return }
        phase = .moving
        busyText = "Scanne \(names.joined(separator: ", ")) …"
        Task {
            let outcome = await Task.detached { () -> Result<AdminScan, Error> in
                Result {
                    let data = try runAsAdmin([program, "--admin-scan"] + names,
                                              prompt: "SSD-Check möchte die Ordner anderer Benutzer lesen: \(names.joined(separator: ", ")).")
                    return try JSONDecoder().decode(AdminScan.self, from: data)
                }
            }.value
            phase = .ready
            switch outcome {
            case .success(let result):
                guard let usersNode else { return }
                graft(result, into: usersNode)
                marked.clear()
                sortCache = [:]
                details = [:]
                scannedUsers = Set(names)
                selectedNode = nil
                folder = usersNode
                page = .folders
                if result.unreadable > 0 {
                    notice = Notice(title: "Nicht alles lesbar",
                                    text: "\(result.unreadable) Ordner und Dateien blieben gesperrt. Dafür braucht SSD-Check Festplattenvollzugriff in den Systemeinstellungen.")
                }
            case .failure(let error):
                if !(error is AdminCancelled) { notice = Notice(title: "Scan nicht möglich", text: error.localizedDescription) }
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
    private func pauseButton() {
        buttonReady = false
        Task {
            try? await Task.sleep(for: .milliseconds(700))
            buttonReady = true
        }
    }

    /// Verschiebt bestätigte Einträge anderer Benutzer. Liefert je Eintrag "" oder den Grund.
    func moveOthers(_ items: [Suggestion]) async -> [String] {
        guard let program = Bundle.main.executablePath else { return items.map { _ in "Programm nicht gefunden." } }
        let request = items.map { AdminItem(path: $0.path, inode: $0.node.inode, isFolder: $0.node.kind == .folder) }
        return await Task.detached { () -> [String] in
            do {
                let list = try JSONEncoder().encode(request).base64EncodedString()
                let data = try runAsAdmin([program, "--admin-trash", list],
                                          prompt: "SSD-Check möchte bei anderen Benutzern \(request.count == 1 ? "1 Eintrag" : "\(request.count) Einträge") in deren Papierkorb legen.")
                let answers = try JSONDecoder().decode([String].self, from: data)
                guard answers.count == request.count else { throw TrashProblem("Unklare Antwort. Bitte neu scannen.") }
                return answers
            } catch {
                let reason = error is AdminCancelled ? "Passwortabfrage abgebrochen." : error.localizedDescription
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
            Text("Von „\(user)“ in den Papierkorb legen?").font(.title2.bold())
            if model.questionCount > 1 {
                Text("Frage \(model.questionCount - model.questions.count + 1) von \(model.questionCount)").foregroundStyle(.secondary)
            }
            HStack(alignment: .top) {
                NodeSymbol(node: item.node)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.node.name).font(.headline)
                    Text(item.path).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                }
                Spacer()
                Text(formatted(item.size)).monospacedDigit()
            }
            .padding(12).background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
            Text("Das gehört nicht dir. Es kommt in den Papierkorb von „\(user)“ und kann dort zurückgeholt werden. Platz wird erst frei, wenn „\(user)“ den Papierkorb leert.")
                .foregroundStyle(.secondary)
            Spacer()
            HStack {
                Button("Alles abbrechen") { model.confirming = false }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Behalten") { model.answerQuestion(false) }.disabled(!model.buttonReady)
                Button("In den Papierkorb legen", role: .destructive) { model.answerQuestion(true) }.disabled(!model.buttonReady)
            }
        }
        .padding(20).frame(width: 600, height: 440)
    }
}
