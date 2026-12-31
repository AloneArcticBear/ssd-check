//claude
import QuickLook
import SwiftUI

struct ContentView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            UpdateBar()
            switch model.phase {
            case .start: StartView()
            case .scanning: ScanningView()
            case .ready, .moving: ResultView()
            }
        }
        .frame(minWidth: 820, minHeight: 520)
        .alert(model.notice?.title ?? "", isPresented: Binding(
            get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })) {
            if let locked = model.notice?.locked, !locked.isEmpty {
                Button(t("Im Finder zeigen")) { model.reveal(locked) }
            }
            if let link = model.notice?.link {
                Button(t("Webseite öffnen")) { NSWorkspace.shared.open(link) }
            }
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.notice?.text ?? "")
        }
    }
}

struct StartView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "internaldrive").font(.system(size: 72)).foregroundStyle(.tint)
            Text("SSD-Check").font(.largeTitle.bold())
            Text(t("Findet Speicherfresser und schlägt vor, was weg kann.")).foregroundStyle(.secondary)
            DiskBar().frame(width: 360)
            Button { model.startScan("/") } label: {
                Text(t("Ganzen Mac scannen")).frame(width: 200)
            }
            .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
            ScanFolderMenu().fixedSize()
            VStack(spacing: 6) {
                Text(t("Für ein vollständiges Ergebnis braucht die App Festplattenvollzugriff. Danach neu starten."))
                Button(t("Einstellungen öffnen")) { model.openPrivacySettings() }.buttonStyle(.link)
            }
            .font(.callout).foregroundStyle(.secondary).padding(.top, 8)
            HStack {
                WatchButton()
                LanguageMenu().fixedSize()
            }
        }
        .padding(40).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ScanFolderMenu: View {
    var body: some View {
        Menu { ScanFolderOptions() } label: { Label(t("Ordner scannen"), systemImage: "folder.badge.gearshape") }
            .help(t("Einen bestimmten Ordner scannen"))
    }
}

/// Häufige Orte und freie Auswahl, für das Fenster und die Menüleiste.
struct ScanFolderOptions: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let users = otherUsers(home: model.home)
        let drives = externalDrives()
        Button(t("Mein Benutzerordner")) { model.scanFolder(model.home) }
        ForEach(users, id: \.self) { user in
            Button(t("Benutzer „%1“ (Admin-Passwort)", user)) { model.scanFolder(usersFolder + "/" + user) }
        }
        Button(t("Für alle Benutzer (Shared)")) { model.scanFolder(usersFolder + "/Shared") }
        Divider()
        Button(t("Programme")) { model.scanFolder("/Applications") }
        Button(t("Library für alle Benutzer")) { model.scanFolder("/Library") }
        if !drives.isEmpty {
            Divider()
            ForEach(drives, id: \.self) { drive in
                Button(t("Laufwerk „%1“", (drive as NSString).lastPathComponent)) { model.scanFolder(drive) }
            }
        }
        Divider()
        Button(t("Anderen Ordner auswählen …")) { model.chooseFolder() }
    }
}

struct LanguageMenu: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Menu { LanguageOptions() } label: { Label(t("Sprache"), systemImage: "globe") }.help(t("Sprache"))
    }
}

/// Für das Fenster und die Menüleiste.
struct LanguageOptions: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Picker(t("Sprache"), selection: Binding(get: { Language.chosen ?? "" }, set: { model.chooseLanguage($0.isEmpty ? nil : $0) })) {
            Text(t("Wie macOS")).tag("")
            ForEach(Language.all, id: \.code) { Text($0.name).tag($0.code) }
        }
        .pickerStyle(.inline).labelsHidden()
    }
}

struct ScanningView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 14) {
            ProgressView().controlSize(.large)
            Text(t("%1 Dateien gelesen", model.progressFiles)).font(.title3).monospacedDigit()
            Text(model.shortPath(model.progressPath)).font(.callout).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle).frame(maxWidth: 560)
            Button(t("Abbrechen")) { model.cancelScan() }.keyboardShortcut(.cancelAction)
            Text(t("Bleibt die Zahl stehen, wartet macOS auf deine Erlaubnis für einen Ordner."))
                .font(.caption).foregroundStyle(.secondary).padding(.top, 8)
        }
        .padding(40).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct DiskBar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if let disk = model.disk, disk.total > 0 {
            let used = Double(disk.total - disk.free) / Double(disk.total)
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: used).tint(used > 0.9 ? .red : used > 0.75 ? .orange : .accentColor)
                Text(t("%1 frei von %2", formatted(disk.free), formatted(disk.total)))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct ResultView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        NavigationSplitView {
            List(selection: $model.page) {
                Label(t("Übersicht"), systemImage: "square.grid.2x2").tag(Page.overview)
                Section(t("Neuer Scan")) {
                    Button { model.startScan("/") } label: { Label(t("Ganzen Mac scannen"), systemImage: "internaldrive") }
                        .buttonStyle(.plain)
                    ScanFolderMenu().menuStyle(.button).buttonStyle(.plain)
                }
                Section(t("Vorschläge")) {
                    ForEach(model.categories) { category in
                        HStack {
                            Label(category.title, systemImage: category.symbol)
                            Spacer()
                            Text(formatted(model.size(of: category))).font(.caption).foregroundStyle(.secondary)
                        }
                        .tag(Page.category(category))
                    }
                }
                Section(t("Speicher")) {
                    Label(t("Alle Ordner"), systemImage: "folder").tag(Page.folders)
                    Label(t("Veränderungen"), systemImage: "chart.line.uptrend.xyaxis").tag(Page.changes)
                    Label(t("Doppelte Dateien"), systemImage: "doc.on.doc").tag(Page.duplicates)
                    Label(t("Nach iCloud auslagern"), systemImage: "icloud.and.arrow.up").tag(Page.cloud)
                    Label(t("Apps entfernen"), systemImage: "xmark.app").tag(Page.apps)
                    Label(t("Schnappschüsse"), systemImage: "clock.arrow.circlepath").tag(Page.snapshots)
                    WatchButton().buttonStyle(.plain)
                    if model.usersNode != nil, !otherUsers(home: model.home).isEmpty {
                        Button { model.scanOtherUsers() } label: { Label(t("Andere Benutzer scannen"), systemImage: "person.2") }
                            .buttonStyle(.plain)
                            .help(t("Fragt nach deinem Admin-Passwort und liest die Ordner anderer Benutzer"))
                        ForEach(model.scannedUsers.sorted(), id: \.self) { user in
                            if let trash = model.trashFolder(of: user) {
                                Button { model.showTrash(of: user) } label: {
                                    HStack {
                                        Label(t("Papierkorb von „%1“", user), systemImage: "trash").lineLimit(1)
                                        Spacer()
                                        Text(formatted(trash.size)).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                Section(t("Einstellungen")) {
                    Label(t("Warnung bei wenig Platz"), systemImage: "bell").tag(Page.alarm)
                    Label(t("Ausnahmen"), systemImage: "eye.slash").tag(Page.exceptions)
                }
            }
            .navigationSplitViewColumnWidth(min: 230, ideal: 260)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) { Divider(); DiskBar().padding(12) }.background(Color(nsColor: .windowBackgroundColor))
            }
        } detail: {
            VStack(spacing: 0) {
                switch model.page ?? .overview {
                case .overview: OverviewPage()
                case .category(let category): CategoryPage(category: category)
                case .folders: FolderPage()
                case .changes: ChangesPage()
                case .duplicates: DuplicatesPage()
                case .cloud: CloudPage()
                case .alarm: AlarmPage()
                case .exceptions: ExceptionsPage()
                case .apps: AppsPage()
                case .snapshots: SnapshotsPage()
                }
                Divider()
                ActionBar()
            }
        }
        .disabled(model.phase == .moving)
        .toolbar {
            ScanFolderMenu()
            Button { model.startScan("/") } label: { Label(t("Neu scannen"), systemImage: "arrow.clockwise") }
                .help(t("Ganzen Mac neu scannen"))
            WatchButton()
            LanguageMenu()
        }
        .quickLookPreview(Binding(get: { model.listing ? nil : model.preview }, set: { if !model.listing { model.preview = $0 } }))
        .sheet(isPresented: $model.listing, onDismiss: { model.listingClosed() }) { ListSheet() }
        .sheet(item: $model.removal, onDismiss: { model.removalClosed() }) { RemovalSheet(removal: $0) }
        .sheet(item: $model.unlocking) { UnlockSheet(item: $0) }
        .sheet(item: $model.openTrash) { EmptyTrashSheet(trash: $0) }
        .sheet(isPresented: $model.confirming, onDismiss: { if model.phase != .moving { model.restoreMarks() } }) {
            if !model.askingOwn, let item = model.questions.first { OtherUserQuestion(item: item) } else { ConfirmSheet() }
        }
    }
}

struct OverviewPage: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 14) {
                    SummaryCard(title: t("Sicher löschbar"), size: model.safeSize, color: .green,
                                text: t("Wird bei Bedarf neu erzeugt")) { model.showList(safe: true) }
                    SummaryCard(title: t("Erst prüfen"), size: model.checkSize, color: .orange,
                                text: t("Könntest du noch brauchen")) { model.showList(safe: false) }
                }
                if let missing = model.missingSize { MissingCard(missing: missing) }
                if !model.changeList.isEmpty { ChangeCard() }
                AdviceCard()
                if !model.blocked.isEmpty || model.unreadable > 0 { AccessHint() }
                if model.categories.isEmpty {
                    Text(t("Keine Vorschläge gefunden.")).foregroundStyle(.secondary)
                }
                let biggest = Double(model.categories.first.map(model.size(of:)) ?? 1)
                ForEach(model.categories) { category in
                    Button { model.page = .category(category) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: category.symbol).font(.title3).frame(width: 28).foregroundStyle(.tint)
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text(category.title)
                                    Spacer()
                                    Text(formatted(model.size(of: category))).monospacedDigit()
                                }
                                ProgressView(value: Double(model.size(of: category)), total: max(biggest, 1))
                            }
                            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(22)
        }
        .navigationTitle(t("Übersicht"))
    }
}

struct SummaryCard: View {
    let title: String
    let size: Int64
    let color: Color
    let text: String
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).foregroundStyle(.secondary)
                    Text(formatted(size)).font(.system(size: 30, weight: .semibold)).foregroundStyle(color)
                    Text(text).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if size > 0 { Image(systemName: "chevron.right").foregroundStyle(.tertiary) }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(size == 0).help(t("Alles auflisten"))
    }
}

/// Fenster mit allen sicheren oder allen zu prüfenden Vorschlägen, zum Ankreuzen.
struct ListSheet: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let items = model.listed
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(model.listsSafe ? t("Sicher löschbar") : t("Erst prüfen")).font(.title2.bold())
                Text((items.count == 1 ? t("1 Eintrag") : t("%1 Einträge", items.count))
                     + ", " + formatted(items.reduce(0) { $0 + $1.size })).foregroundStyle(.secondary)
            }
            .padding(16)
            Divider()
            List(items, selection: $model.selectedSuggestion) { item in SuggestionRow(item: item) }
            Divider()
            HStack {
                if model.marked.isEmpty {
                    Text(t("Nichts ausgewählt")).foregroundStyle(.secondary)
                } else {
                    Text(t("%1 ausgewählt, %2", model.marked.count, formatted(model.marked.size)))
                    Button(t("Auswahl aufheben")) { model.marked.clear() }.buttonStyle(.link)
                }
                Spacer()
                if model.listsSafe { Button(t("Alles Sichere ankreuzen")) { model.markSafe() } }
                Button(t("Schließen")) { model.listing = false }.keyboardShortcut(.cancelAction)
                Button(t("In den Papierkorb …")) { model.askAfterListing() }
                    .buttonStyle(.borderedProminent).disabled(model.marked.isEmpty)
            }
            .padding(12)
        }
        .frame(width: 780, height: 520)
        .quickLookPreview($model.preview)
    }
}

/// Belegter Platz, der im Scan fehlt, und was man dagegen tun kann.
struct MissingCard: View {
    @EnvironmentObject var model: AppModel
    let missing: Int64

    var body: some View {
        let access = model.hasFullAccess
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "questionmark.circle.fill").foregroundStyle(.red)
            VStack(alignment: .leading, spacing: 3) {
                Text(t("%1 sind belegt, fehlen aber im Scan", formatted(missing))).bold()
                if let space = model.space {
                    Text(t("Gefunden: %1 von %2. macOS selbst belegt zusätzlich %3.", formatted(max(0, space.dataUsed - missing)),
                           formatted(space.dataUsed), formatted(space.system)))
                }
                if !access { Text(t("Meist sind es gesperrte Ordner. Gib der App Festplattenvollzugriff, starte sie neu und scanne noch einmal.")) }
                if model.usersNode != nil, !Set(otherUsers(home: model.home)).isSubset(of: model.scannedUsers) {
                    Text(t("Auch andere Benutzer sind noch nicht gescannt. Das geht links in der Seitenleiste."))
                }
                if access {
                    Text(t("Oft sind es Schnappschüsse von Time Machine. Sie behalten, was du zuletzt gelöscht hast, und verschwinden meist nach etwa einem Tag. Das Festplattendienstprogramm zeigt sie."))
                    Text(t("Der Rest sind gesperrte Ordner von macOS. Das ist normal."))
                } else {
                    Text(t("Bleibt danach viel übrig, können es Schnappschüsse von Time Machine sein. Die zeigt das Festplattendienstprogramm."))
                }
            }
            .font(.callout)
            Spacer()
            if access {
                Button(t("Schnappschüsse ansehen")) { model.page = .snapshots }
            } else {
                Button(t("Einstellungen öffnen")) { model.openPrivacySettings() }
            }
        }
        .padding(12)
        .background(.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }
}

/// Kurzer Hinweis, was seit dem letzten Scan am meisten gewachsen ist.
struct ChangeCard: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if let old = model.comparedScan, let new = model.currentScan {
            let delta = new.total - old.total
            HStack(spacing: 10) {
                Image(systemName: "chart.line.uptrend.xyaxis").foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(delta >= 0 ? t("%1 mehr als am %2", formatted(delta), localDate(old.date, .abbreviated))
                         : t("%1 weniger als am %2", formatted(-delta), localDate(old.date, .abbreviated))).bold()
                    if let top = model.changeList.filter({ $0.delta > 0 }).max(by: { $0.delta < $1.delta }) {
                        Text(t("Am meisten gewachsen: %1 (+%2)", model.shortPath(top.path), formatted(top.delta)))
                            .font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                }
                Spacer()
                Button(t("Veränderungen ansehen")) { model.page = .changes }
            }
            .padding(12)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
        }
    }
}

/// Kopiert die ganze Übersicht als fertige Frage für eine KI.
struct AdviceCard: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let copied = model.root != nil && model.copiedNode == model.root?.id
        HStack(spacing: 10) {
            Image(systemName: "sparkles").foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(t("Von einer KI beraten lassen")).bold()
                Text(t("Kopiert Vorschläge und größte Ordner als fertige Frage, zum Einfügen in Claude oder eine andere KI. Enthält Namen und Größen, keine Inhalte."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Button { model.copyOverviewForAI() } label: {
                Label(copied ? t("Kopiert") : t("Alles für KI kopieren"), systemImage: copied ? "checkmark" : "doc.on.doc")
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct AccessHint: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let access = model.hasFullAccess
        HStack(spacing: 10) {
            Image(systemName: "lock").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                if !model.blocked.isEmpty {
                    Text(t("Kein Zugriff, fehlt hier: %1", model.blocked.joined(separator: ", "))).bold()
                }
                Text(access ? t("%1 Ordner und Dateien blieben gesperrt. Meist gehören sie macOS oder anderen Benutzern.", model.unreadable)
                     : t("%1 Ordner und Dateien waren nicht lesbar. Mit Festplattenvollzugriff wird der Scan vollständiger.", model.unreadable))
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if !access { Button(t("Einstellungen öffnen")) { model.openPrivacySettings() } }
        }
        .padding(12)
        .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct CategoryPage: View {
    @EnvironmentObject var model: AppModel
    let category: Category

    var body: some View {
        let items = model.items(in: category)
        List(items, selection: $model.selectedSuggestion) { item in SuggestionRow(item: item) }
            .navigationTitle(category.title)
            .toolbar {
                if items.contains(where: \.safe) {
                    Button(t("Sichere ankreuzen")) { model.markSafe(in: category) }
                }
            }
    }
}

struct MarkBox: View {
    @EnvironmentObject var model: AppModel
    let item: Suggestion

    var body: some View {
        let reason = model.lockReason(item)
        if let reason, model.canUnlock(item) {
            Button { model.startUnlock(item) } label: {
                Image(systemName: "lock.fill").font(.caption).frame(width: 16, height: 16).contentShape(Rectangle())
            }
            .buttonStyle(.borderless).accessibilityLabel(t("%1 freischalten", item.title))
            .help(t("%1 Zum Freischalten anklicken.", reason))
        } else {
            Toggle(item.title, isOn: Binding(
                get: { model.marked.contains(item.path) || model.marked.covers(item.path) },
                set: { model.setMarked(item, $0) }))
                .toggleStyle(.checkbox).labelsHidden().disabled(reason != nil)
                .help(reason ?? t("Zum Löschen auswählen"))
        }
    }
}

struct SuggestionRow: View {
    @EnvironmentObject var model: AppModel
    let item: Suggestion

    var body: some View {
        HStack(spacing: 12) {
            MarkBox(item: item)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(item.title).lineLimit(1)
                    Text(item.safe ? t("sicher") : t("prüfen")).font(.caption2)
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background((item.safe ? Color.green : .orange).opacity(0.2), in: Capsule())
                    if item.leftover {
                        Text(t("Rest?")).font(.caption2).padding(.horizontal, 6).padding(.vertical, 1)
                            .background(Color.purple.opacity(0.2), in: Capsule())
                            .help(t("Vermutlich Rest einer gelöschten App"))
                    }
                }
                Text(item.hint).font(.callout).foregroundStyle(.secondary)
                Text(model.shortPath(item.path)).font(.caption).foregroundStyle(.tertiary)
                    .lineLimit(1).truncationMode(.middle).help(item.path)
            }
            Spacer()
            Text(formatted(item.size)).monospacedDigit()
            CopyForAIButton(node: item.node, hint: item.hint, showsText: false)
            Button { model.exclude(item.path) } label: {
                Image(systemName: "eye.slash").frame(width: 26, height: 26).contentShape(Rectangle())
            }
                .buttonStyle(.borderless).accessibilityLabel(t("Nie vorschlagen")).help(t("Nie wieder vorschlagen. Rückgängig geht es unter „Ausnahmen“."))
            Button { model.reveal(item.path) } label: {
                Image(systemName: "magnifyingglass").frame(width: 26, height: 26).contentShape(Rectangle())
            }
                .buttonStyle(.borderless).help(t("Im Finder zeigen"))
        }
        .padding(.vertical, 4)
    }
}

/// Kopiert eine fertige Frage mit Pfad, Größe und Inhalt, zum Einfügen in eine KI.
struct CopyForAIButton: View {
    @EnvironmentObject var model: AppModel
    let node: Node
    let hint: String?
    let showsText: Bool

    var body: some View {
        let copied = model.copiedNode == node.id
        Button { model.copyForAI(node, hint: hint) } label: {
            let symbol = copied ? "checkmark" : "sparkles"
            if showsText {
                Label(copied ? t("Kopiert") : t("Für KI kopieren"), systemImage: symbol)
            } else {
                Image(systemName: symbol).frame(width: 26, height: 26).contentShape(Rectangle())
            }
        }
        .modifier(BorderlessIf(active: !showsText))
        .accessibilityLabel(copied ? t("Kopiert") : t("Für KI kopieren"))
        .help(t("Kopiert eine fertige Frage mit Namen und Größen. Füge sie in Claude oder eine andere KI ein."))
    }
}

private struct BorderlessIf: ViewModifier {
    let active: Bool
    func body(content: Content) -> some View {
        if active { content.buttonStyle(.borderless) } else { content.buttonStyle(.bordered) }
    }
}

struct ActionBar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack {
            if model.phase == .moving {
                ProgressView().controlSize(.small)
                Text(model.busyText)
            } else if model.marked.isEmpty {
                Text(t("Nichts ausgewählt")).foregroundStyle(.secondary)
            } else {
                Text(t("%1 ausgewählt, %2", model.marked.count, formatted(model.marked.size)))
                Button(t("Auswahl aufheben")) { model.marked.clear() }.buttonStyle(.link)
            }
            Spacer()
            if model.safeSize > 0 { Button(t("Alles Sichere ankreuzen")) { model.markSafe() } }
            Button(t("In den Papierkorb …")) { model.askBeforeMoving() }
                .buttonStyle(.borderedProminent).disabled(model.marked.isEmpty)
        }
        .padding(12)
    }
}

struct ConfirmSheet: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(t("In den Papierkorb legen?")).font(.title2.bold())
            Text(t("Ausgewählt: %1, %2. Bis du den Papierkorb leerst, kannst du alles zurückholen.", model.ownMarked.count, formatted(model.ownMarked.reduce(0) { $0 + $1.size })))
                .foregroundStyle(.secondary)
            List(model.ownMarked) { item in
                HStack(alignment: .top) {
                    Image(systemName: item.safe ? "checkmark.circle" : "exclamationmark.triangle.fill")
                        .foregroundStyle(item.safe ? .green : .orange)
                    VStack(alignment: .leading) {
                        Text(item.title)
                        Text(item.hint).font(.caption).foregroundStyle(.secondary)
                        if let reason = model.unlocked[item.path] {
                            Text(t("Von dir freigeschaltet. Grund der Sperre: %1", reason)).font(.caption).foregroundStyle(.red)
                        }
                        Text(model.shortPath(item.path)).font(.caption).foregroundStyle(.tertiary)
                    }
                    Spacer()
                    Text(formatted(item.size)).monospacedDigit()
                }
            }
            .frame(minHeight: 220)
            HStack {
                Spacer()
                Button(t("Abbrechen")) { model.confirming = false }.keyboardShortcut(.cancelAction)
                // Absichtlich ohne Enter-Kürzel, damit nichts aus Versehen verschoben wird.
                Button(t("In den Papierkorb legen"), role: .destructive) { model.answerOwn() }
            }
        }
        .padding(20).frame(width: 600, height: 440)
    }
}
