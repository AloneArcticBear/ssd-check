//claude
import ServiceManagement
import SwiftUI
import UserNotifications

/// Warnt bei wenig Platz. Dafür läuft SSD-Check nach dem Schließen des Fensters in der Menüleiste weiter.
@MainActor
final class AlarmModel: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = AlarmModel()
    static let limits = [5, 10, 20, 50, 100]

    @Published private(set) var active = UserDefaults.standard.bool(forKey: "PlatzWarnung")
    @Published var limit = UserDefaults.standard.object(forKey: "PlatzGrenze") as? Int ?? 20 {     // GB
        didSet { UserDefaults.standard.set(limit, forKey: "PlatzGrenze"); alarm = SpaceAlarm(); check() }
    }
    @Published private(set) var free: Int64 = 0
    @Published private(set) var notificationsBlocked = false
    @Published private(set) var atLogin = false
    @Published var problem: String?
    private var alarm = SpaceAlarm()
    private var timer: Timer?

    var isLow: Bool { free < Int64(limit) * 1_000_000_000 }

    func start() {
        if Bundle.main.bundleIdentifier != nil { UNUserNotificationCenter.current().delegate = self }
        refresh()
        schedule()
    }

    func setActive(_ on: Bool) {
        // macOS meldet den Zustand des Symbols auch ungefragt zurück. Ohne diese Zeile dreht sich das im Kreis.
        guard on != active else { return }
        active = on
        UserDefaults.standard.set(on, forKey: "PlatzWarnung")
        alarm = SpaceAlarm()
        schedule()
        guard on else { if atLogin { setAtLogin(false) }; return }
        Task {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            refresh()
            check()
        }
    }

    func setAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            problem = nil
        } catch { problem = error.localizedDescription }
        refresh()
    }

    func refresh() {
        free = freeSpace(NSHomeDirectory()) ?? free
        atLogin = SMAppService.mainApp.status == .enabled
        Task {
            let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            notificationsBlocked = status == .denied
        }
    }

    private func schedule() {
        timer?.invalidate()
        timer = nil
        guard active else { return }
        let timer = Timer(timeInterval: 300, repeats: true) { _ in MainActor.assumeIsolated { AlarmModel.shared.check() } }
        timer.tolerance = 60
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        check()
    }

    private func check() {
        guard active, let now = freeSpace(NSHomeDirectory()) else { return }
        free = now
        guard alarm.shouldWarn(free: now, limit: Int64(limit) * 1_000_000_000) else { return }
        let content = UNMutableNotificationContent()
        content.title = t("Wenig Platz auf der SSD")
        content.body = t("Nur noch %1 frei. SSD-Check zeigt dir, was weg kann.", formatted(now))
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "platz", content: content, trigger: nil))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await MainActor.run { AppDelegate.showMainWindow() }
    }
}

/// Beendet die App mit dem Fenster, außer die Warnung ist an. Dann bleibt nur das Symbol in der Menüleiste.
final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor static var openMain: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        AlarmModel.shared.start()
        // Beim Anmelden gestartet: nur in der Menüleiste erscheinen.
        let event = NSAppleEventManager.shared().currentAppleEvent
        let atLogin = event?.eventID == kAEOpenApplication && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        if atLogin, AlarmModel.shared.active {
            DispatchQueue.main.async {
                NSApp.windows.filter(\.canBecomeMain).forEach { $0.close() }
                NSApp.setActivationPolicy(.accessory)
            }
        }
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { note in
            let closing = note.object as? NSWindow
            MainActor.assumeIsolated {
                guard AlarmModel.shared.active, closing?.canBecomeMain == true,
                      !NSApp.windows.contains(where: { $0 !== closing && $0.canBecomeMain && ($0.isVisible || $0.isMiniaturized) }) else { return }
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !AlarmModel.shared.active }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { Self.showMainWindow() }
        return true
    }

    @MainActor static func showMainWindow() {
        NSApp.setActivationPolicy(.regular)
        openMain?()
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// Merkt sich, wie das Hauptfenster aufgeht, für Klicks auf Mitteilung und Dock.
struct WindowOpener: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View { Color.clear.onAppear { AppDelegate.openMain = { openWindow(id: "main") } } }
}

struct AlarmScene: Scene {
    @ObservedObject private var alarm = AlarmModel.shared

    var body: some Scene {
        MenuBarExtra(isInserted: Binding(get: { alarm.active }, set: { alarm.setActive($0) })) {
            AlarmMenu()
        } label: {
            Image(systemName: alarm.isLow ? "externaldrive.badge.exclamationmark" : "internaldrive")
        }
    }
}

/// Inhalt des Symbols in der Menüleiste.
struct AlarmMenu: View {
    @ObservedObject var alarm = AlarmModel.shared
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(t("%1 frei", formatted(alarm.free)))
        Button(t("SSD-Check öffnen")) {
            openWindow(id: "main")
            AppDelegate.showMainWindow()
        }
        Divider()
        Button(t("Warnung ausschalten")) {
            alarm.setActive(false)
            if !NSApp.windows.contains(where: { $0.canBecomeMain && $0.isVisible }) { NSApp.terminate(nil) }
        }
        Button(t("SSD-Check beenden")) { NSApp.terminate(nil) }
    }
}

struct AlarmPage: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var alarm = AlarmModel.shared

    var body: some View {
        Form {
            Section {
                Toggle(t("Bei wenig Platz warnen"), isOn: Binding(get: { alarm.active }, set: { alarm.setActive($0) }))
                Picker(t("Warnen unter"), selection: $alarm.limit) {
                    ForEach(AlarmModel.limits, id: \.self) { Text("\($0) GB").tag($0) }
                }
                .disabled(!alarm.active)
                Toggle(t("Beim Anmelden starten"), isOn: Binding(get: { alarm.atLogin }, set: { alarm.setAtLogin($0) })).disabled(!alarm.active)
            } footer: {
                Text(t("SSD-Check prüft dann alle fünf Minuten den freien Platz. Schließt du das Fenster, bleibt ein Symbol in der Menüleiste."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            LabeledContent(t("Gerade frei"), value: formatted(alarm.free))
            if alarm.active, alarm.notificationsBlocked {
                HStack {
                    Label(t("Mitteilungen sind für SSD-Check ausgeschaltet, die Warnung käme nicht an."), systemImage: "bell.slash").foregroundStyle(.orange)
                    Spacer()
                    Button(t("Einstellungen öffnen")) {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") { NSWorkspace.shared.open(url) }
                    }
                }
            }
            if let problem = alarm.problem { Text(problem).foregroundStyle(.red) }
        }
        .formStyle(.grouped)
        .onAppear { alarm.refresh() }
        .navigationTitle(t("Warnung bei wenig Platz"))
    }
}
