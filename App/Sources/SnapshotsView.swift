//claude
import SwiftUI

/// Lokale Schnappschüsse von Time Machine. Nur ansehen, macOS räumt sie selbst weg.
struct SnapshotsPage: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let dates = model.snapshots {
                Text(dates.isEmpty ? t("Keine Schnappschüsse") : dates.count == 1 ? t("1 Schnappschuss") : t("%1 Schnappschüsse", dates.count))
                    .font(.title2.bold())
                Text(t("Time Machine hält damit stündlich fest, wie deine SSD aussah. Was du danach löschst, belegt weiter Platz, bis alle Schnappschüsse weg sind, die es enthalten."))
                Text(t("macOS löscht jeden normalerweise nach etwa 24 Stunden, bei Platzmangel früher. Wie viel Platz sie belegen, verrät macOS nicht."))
                    .foregroundStyle(.secondary)
                List(dates, id: \.self) { date in
                    HStack {
                        Image(systemName: "clock.arrow.circlepath").foregroundStyle(.tint)
                        Text(localDate(date, .long))
                        Spacer()
                        Text(t("verschwindet etwa: %1", localDate(date.addingTimeInterval(24 * 3600), .abbreviated))).foregroundStyle(.secondary)
                    }
                }
                HStack {
                    Button(t("Aktualisieren")) { Task { await model.loadSnapshots() } }
                    Button(t("Festplattendienstprogramm öffnen")) { model.openDiskUtility() }
                }
            } else {
                Text(t("macOS gibt gerade keine Auskunft über Schnappschüsse.")).foregroundStyle(.secondary)
                Spacer()
            }
        }
        .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task { await model.loadSnapshots() }
        .navigationTitle(t("Schnappschüsse"))
    }
}

extension AppModel {
    func loadSnapshots() async { snapshots = await Task.detached { localSnapshots() }.value }
}
