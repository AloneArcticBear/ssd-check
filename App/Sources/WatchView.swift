//claude
import AppKit
import SwiftUI

let watchWindow = "beobachten"

@MainActor
final class WatchModel: ObservableObject {
    @Published var programs: [WritingProgram] = []
    @Published var selected: String?
    @Published var began: Date?
    @Published var lasted: TimeInterval = 0
    @Published var active = false

    private let watcher = WriteWatcher(home: resolved(NSHomeDirectory()) ?? NSHomeDirectory())
    private var round = 0
    private var activity: NSObjectProtocol?
    private var icons: [String: NSImage] = [:]

    var total: Int64 { programs.reduce(0) { $0 + $1.written } }

    func start() {
        guard !active else { return }
        round += 1
        let current = round
        programs = []
        selected = nil
        lasted = 0
        began = Date()
        active = true
        // Sonst bremst macOS die Messung, sobald das Fenster verdeckt ist.
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Beobachten")
        watcher.start { [weak self] list in
            Task { @MainActor in
                // Späte Meldungen einer beendeten Beobachtung nicht mehr anzeigen.
                guard let self, self.active, self.round == current else { return }
                self.programs = list
                self.lasted = Date().timeIntervalSince(self.began ?? Date())
            }
        }
    }

    func stop() {
        guard active else { return }
        active = false
        watcher.stop()
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }

    func icon(_ path: String) -> NSImage {
        if let known = icons[path] { return known }
        let icon = NSWorkspace.shared.icon(forFile: path)
        icons[path] = icon
        return icon
    }
}

struct WatchView: View {
    @EnvironmentObject var model: AppModel      // zeichnet bei Sprachwechsel neu
    @EnvironmentObject var watch: WatchModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button { watch.active ? watch.stop() : watch.start() } label: {
                    Label(watch.active ? t("Beobachten beenden") : t("Beobachten starten"),
                          systemImage: watch.active ? "stop.fill" : "record.circle")
                }
                .buttonStyle(.borderedProminent).tint(watch.active ? .red : .accentColor)
                if watch.began != nil {
                    Text(Duration.seconds(watch.lasted.rounded(.down)).formatted(.time(pattern: .hourMinuteSecond))).monospacedDigit()
                    Text(t("%1 geschrieben", formatted(watch.total))).monospacedDigit()
                }
                Spacer()
            }
            .padding(12)
            Divider()
            if watch.began == nil {
                VStack(spacing: 10) {
                    Image(systemName: "eye").font(.system(size: 48)).foregroundStyle(.tint)
                    Text(t("Welche Programme schreiben gerade auf die SSD?")).font(.title3.bold())
                    Text(t("Starte die Beobachtung und benutze deinen Mac ganz normal. Hier siehst du dann, welches Programm wie viel schreibt und in welche Dateien."))
                        .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 460)
                }
                .padding(30).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HSplitView {
                    List(watch.programs, selection: $watch.selected) { program in WatchedProgramRow(program: program) }
                        .frame(minWidth: 280, idealWidth: 330, maxHeight: .infinity)
                    WatchedFiles(program: watch.programs.first { $0.id == watch.selected })
                        .frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            Divider()
            Text(t("Sichtbar sind nur Programme, die unter deinem Benutzer laufen. Sehr kurze Schreibvorgänge können fehlen. Bei älteren Dateien zählt der Zuwachs erst ab dem ersten Bemerken."))
                .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(10)
        }
        .frame(minWidth: 760, minHeight: 460)
        .onDisappear { watch.stop() }
    }
}

struct WatchedProgramRow: View {
    @EnvironmentObject var watch: WatchModel
    let program: WritingProgram

    var body: some View {
        HStack(spacing: 10) {
            if program.path.isEmpty {
                Image(systemName: "questionmark.app.dashed").font(.title2).frame(width: 28, height: 28).foregroundStyle(.secondary)
            } else {
                Image(nsImage: watch.icon(program.path)).resizable().frame(width: 28, height: 28)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(program.path.isEmpty ? t("Nicht zugeordnet") : program.name).lineLimit(1).truncationMode(.middle)
                Text(program.files.count == 1 ? t("1 Datei") : t("%1 Dateien", program.files.count))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            if !program.path.isEmpty {
                VStack(alignment: .trailing, spacing: 1) {
                    Text(formatted(program.written)).monospacedDigit()
                    if program.perSecond > 0 {
                        Text(t("%1 pro Sekunde", formatted(program.perSecond))).font(.caption).foregroundStyle(.orange).monospacedDigit()
                    }
                }
            }
        }
        .padding(.vertical, 3)
        .help(program.path.isEmpty ? t("Geänderte Dateien, bei denen das Programm nicht erkennbar war") : program.path)
    }
}

struct WatchedFiles: View {
    @EnvironmentObject var model: AppModel
    let program: WritingProgram?

    var body: some View {
        if let program {
            if program.files.isEmpty {
                hint(t("Noch keine Datei dieses Programms bemerkt."))
            } else {
                List(program.files) { file in row(file) }
            }
        } else {
            hint(t("Wähle links ein Programm aus, um seine Dateien zu sehen."))
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary).padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func row(_ file: WrittenFile) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text((file.path as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle).strikethrough(file.gone)
                    if file.guessed {
                        Text(t("vermutlich")).font(.caption2).padding(.horizontal, 5).background(.orange.opacity(0.2), in: Capsule())
                            .help(t("Das Programm wurde nur am Ordnernamen erkannt"))
                    }
                    if file.gone { Text(t("wieder gelöscht")).font(.caption2).foregroundStyle(.secondary) }
                }
                Text(model.shortPath((file.path as NSString).deletingLastPathComponent)).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 4)
            Text(file.grown > 0 ? "+" + formatted(file.grown) : t("geändert"))
                .monospacedDigit().foregroundStyle(file.grown > 0 ? .primary : .secondary)
            Button { model.reveal(file.path) } label: {
                Image(systemName: "magnifyingglass").frame(width: 24, height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.borderless).disabled(file.gone).help(t("Im Finder zeigen"))
        }
        .help(file.path)
    }
}

/// Öffnet das Beobachtungsfenster.
struct WatchButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button { openWindow(id: watchWindow) } label: { Label(t("Programme beobachten"), systemImage: "eye") }
            .help(t("Zeigt, welche Programme gerade wie viel und wohin schreiben"))
    }
}
