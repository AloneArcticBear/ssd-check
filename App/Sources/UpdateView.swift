//claude
import SwiftUI

@MainActor
final class UpdateModel: ObservableObject {
    @Published var release: Release?
    @Published var installing = false
    @Published var automatic = UserDefaults.standard.object(forKey: "UpdatesSuchen") as? Bool ?? true {
        didSet { UserDefaults.standard.set(automatic, forKey: "UpdatesSuchen") }
    }
    private var searching = false
    let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"

    /// Beim Start: still und höchstens einmal am Tag.
    func checkAtLaunch() async {
        guard automatic, updateCheckDue(last: UserDefaults.standard.object(forKey: "UpdateGesucht") as? Date) else { return }
        if let found = try? await search() { release = found }
    }

    func checkNow(_ model: AppModel) {
        guard !searching, !installing else { return }
        Task {
            do {
                release = try await search()
                if release == nil { model.notice = .init(title: t("SSD-Check ist aktuell"), text: t("Du hast die neueste Version: %1.", version)) }
            } catch {
                model.notice = .init(title: t("Update-Suche nicht möglich"), text: error.localizedDescription, link: URL(string: releasePage))
            }
        }
    }

    /// Neuere Version oder nil. An GitHub geht nur die Anfrage selbst, keine Daten vom Mac.
    private func search() async throws -> Release? {
        searching = true
        defer { searching = false }
        guard let found = parseRelease(try await load(URL(string: releaseInfo)!)) else {
            throw TrashProblem(t("GitHub hat unerwartet geantwortet. Versuche es später noch einmal."))
        }
        UserDefaults.standard.set(Date(), forKey: "UpdateGesucht")
        return isNewer(found.version, than: version) ? found : nil
    }

    private func load(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("SSD-Check", forHTTPHeaderField: "User-Agent")
        let (data, answer) = try await URLSession(configuration: .ephemeral).data(for: request)
        guard (answer as? HTTPURLResponse)?.statusCode == 200 else {
            throw TrashProblem(t("GitHub hat unerwartet geantwortet. Versuche es später noch einmal."))
        }
        return data
    }

    func install(_ model: AppModel) {
        guard let release, !installing else { return }
        installing = true
        Task {
            do {
                let app = Bundle.main.bundleURL
                if let reason = reasonNotToReplace(app) { throw TrashProblem(reason) }
                let archive = try await load(release.download)
                try await Task.detached { try installUpdate(archive, release: release, app: app) }.value
                try reopenAfterQuit(app)
                NSApp.terminate(nil)
            } catch {
                installing = false
                model.notice = .init(title: t("Update nicht möglich"), text: error.localizedDescription, link: URL(string: releasePage))
            }
        }
    }
}

/// Leiste oben im Fenster, sobald es eine neue Version gibt.
struct UpdateBar: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var update: UpdateModel

    var body: some View {
        if let release = update.release {
            HStack(spacing: 10) {
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text(t("Version %1 ist da", release.version)).bold()
                    Text(t("Du hast %1. SSD-Check startet nach dem Update neu, eventuell musst du den Festplattenvollzugriff noch einmal geben.", update.version))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if update.installing {
                    ProgressView().controlSize(.small)
                    Text(t("Wird installiert …"))
                } else {
                    Link(t("Was ist neu?"), destination: URL(string: releasePage + "/tag/v" + release.version)!)
                    Button(t("Später")) { update.release = nil }
                    Button(t("Jetzt installieren")) { update.install(model) }
                        .buttonStyle(.borderedProminent).disabled(model.phase == .scanning || model.phase == .moving)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(.bar)
            .overlay(alignment: .bottom) { Divider() }
        }
    }
}
