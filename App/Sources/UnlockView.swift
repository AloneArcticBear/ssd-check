//claude
import SwiftUI

/// Gesperrte Einträge nach mehreren Warnungen doch auswählen.
extension AppModel {
    private func homeFolder(for path: String) -> String {
        otherUser(of: path, home: home).map { usersFolder + "/" + $0 } ?? home
    }

    /// Lässt sich der gesperrte Eintrag freischalten?
    func canUnlock(_ item: Suggestion) -> Bool {
        guard item.category == .own, item.node.kind != .smallFiles, !marked.covers(item.path) else { return false }
        if let user = otherUser(of: item.path, home: home), !scannedUsers.contains(user) { return false }
        return !isHardLocked(item.path, home: homeFolder(for: item.path))
    }

    func isUnlocked(_ path: String) -> Bool { unlocked[path] != nil && marked.contains(path) }

    func startUnlock(_ item: Suggestion) {
        guard phase == .ready, canUnlock(item) else { return }
        unlockStep = 1
        unlocking = item
        pauseButton()
    }

    func nextUnlockStep() {
        guard buttonReady, let item = unlocking else { return }
        guard unlockStep == 3 else { unlockStep += 1; pauseButton(); return }
        unlocked[item.path] = lockReason(item) ?? ""
        marked.set(item, true)
        unlocking = nil
    }

    func inCloud(_ path: String) -> Bool { isInCloud(path, home: homeFolder(for: path)) }
}

struct UnlockSheet: View {
    @EnvironmentObject var model: AppModel
    let item: Suggestion

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(t("Warnung %1 von 3", model.unlockStep)).foregroundStyle(.secondary)
            Text(title).font(.title2.bold())
            HStack(alignment: .top) {
                NodeSymbol(node: item.node)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.node.label).font(.headline)
                    Text(item.path).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                }
                Spacer()
                Text(formatted(item.size)).monospacedDigit()
            }
            .padding(12).background(.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
            switch model.unlockStep {
            case 1:
                Text(t("Grund der Sperre: %1", model.lockReason(item) ?? "")).bold()
                Text(t("Wenn du nicht genau weißt, was das ist, brich hier ab.")).foregroundStyle(.secondary)
            case 2:
                Text(t("Programme oder Funktionen von macOS können danach nicht mehr starten, Einstellungen vergessen oder Daten verlieren."))
                if model.inCloud(item.path) {
                    Text(t("Dieser Ordner wird mit der Cloud abgeglichen. Das Löschen gilt dann auch für deine anderen Geräte.")).bold().foregroundStyle(.red)
                }
                Text(t("Hast du ein Backup? Beende vorher alle Programme, die dazu gehören.")).foregroundStyle(.secondary)
            default:
                Text(t("Der Eintrag wird jetzt angekreuzt. Gelöscht wird noch nichts: Vor dem Verschieben in den Papierkorb fragt SSD-Check noch einmal."))
            }
            Spacer()
            HStack {
                Button(t("Abbrechen")) { model.unlocking = nil }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(button, role: .destructive) { model.nextUnlockStep() }.disabled(!model.buttonReady)
            }
        }
        .padding(20).frame(width: 600, height: 400)
    }

    private var title: String {
        switch model.unlockStep {
        case 1: return t("Dieser Eintrag ist gesperrt")
        case 2: return t("Das kann Schaden anrichten")
        default: return t("Wirklich freischalten?")
        }
    }

    private var button: String {
        switch model.unlockStep {
        case 1: return t("Trotzdem weiter")
        case 2: return t("Ich kenne das Risiko")
        default: return t("Freischalten und ankreuzen")
        }
    }
}
