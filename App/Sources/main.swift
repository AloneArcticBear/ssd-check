//claude
import SwiftUI

struct SSDCheckApp: App {
    @StateObject private var model = AppModel()
    @StateObject private var watch = WatchModel()
    @StateObject private var update = UpdateModel()
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("SSD-Check", id: "main") {
            ContentView().background(WindowOpener()).environmentObject(model).environmentObject(update)
                .task { await update.checkAtLaunch() }
                .onAppear {
                    // "--scan Ordner" startet direkt mit einem bestimmten Ordner.
                    let arguments = CommandLine.arguments
                    if model.phase == .start, let index = arguments.firstIndex(of: "--scan"),
                       index + 1 < arguments.count {
                        model.startScan(arguments[index + 1])
                    }
                }
        }
        .defaultSize(width: 1020, height: 740)
        .commands {
            CommandGroup(after: .appInfo) {
                Button(t("Nach Updates suchen …")) { update.checkNow(model) }
                Toggle(t("Automatisch nach Updates suchen"), isOn: $update.automatic)
            }
            CommandGroup(replacing: .newItem) {
                Button(t("Ganzen Mac scannen")) { model.startScan("/") }
                Menu(t("Ordner scannen")) { ScanFolderOptions().environmentObject(model) }
                Button(t("Anderen Ordner auswählen …")) { model.chooseFolder() }.keyboardShortcut("o")
            }
            // Wie im Finder: Cmd+1 bis Cmd+4 wechselt die Ansicht.
            CommandGroup(before: .sidebar) {
                ForEach(Array(ViewMode.allCases.enumerated()), id: \.element) { index, mode in
                    Button(t("Als %1", mode.title)) {
                        model.viewMode = mode
                        if model.phase == .ready { model.page = .folders }
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                }
                Menu(t("Sprache")) { LanguageOptions().environmentObject(model) }
                Menu(t("Sortieren nach")) { SortOptions().environmentObject(model) }
                Divider()
            }
        }

        Window(t("Programme beobachten"), id: watchWindow) {
            WatchView().environmentObject(model).environmentObject(watch)
        }
        .defaultSize(width: 860, height: 560)

        AlarmScene()
    }
}

/// "--report [Ordner]" gibt die Vorschläge als Text aus, ohne Fenster.
let arguments = CommandLine.arguments
Language.load()
do {
    // Kurzer Aufruf mit Admin-Rechten, siehe OtherUsers.swift.
    if let answer = try adminCommand(arguments) {
        FileHandle.standardOutput.write(answer)
        exit(0)
    }
} catch {
    FileHandle.standardError.write(Data(error.localizedDescription.utf8))
    exit(1)
}
if let index = arguments.firstIndex(of: "--report") {
    let home = resolved(ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory()) ?? NSHomeDirectory()
    do {
        let result = try scan(index + 1 < arguments.count ? arguments[index + 1] : "/")
        let rules = Rules(home: home, installed: .load(home: home))
        print("Gescannt: \(result.root.path)\t\(result.root.size / MB) MB\t\(result.files) Dateien\t\(result.unreadable) nicht lesbar")
        for item in rules.suggestions(for: result.root) {
            print("\(item.safe ? "sicher" : "prüfen")\t\(item.size / MB) MB\t\(item.category.rawValue)\t\(item.path)\(item.leftover ? "\tRest?" : "")")
        }
        print("Kein Zugriff: \(rules.blockedFolders(in: result.root))")
    } catch {
        print(error.localizedDescription)
        exit(1)
    }
} else {
    SSDCheckApp.main()
}
