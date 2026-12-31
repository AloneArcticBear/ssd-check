//claude
import AppKit
import SwiftUI

func localDate(_ date: Date, _ style: Date.FormatStyle.DateStyle) -> String {
    date.formatted(Date.FormatStyle(date: style, time: .shortened, locale: Language.locale))
}

enum ViewMode: String, CaseIterable, Identifiable {
    case icons = "Symbole", list = "Liste", columns = "Spalten", gallery = "Galerie", map = "Bild"

    var id: String { rawValue }
    var title: String { t(rawValue) }
    var symbol: String {
        switch self {
        case .icons: return "square.grid.2x2"
        case .list: return "list.bullet"
        case .columns: return "rectangle.split.3x1"
        case .gallery: return "squares.below.rectangle"
        case .map: return "rectangle.3.group"
        }
    }
}

/// Darstellung von "Alle Ordner": Ansicht, Sortierung und Bewegung per Tastatur.
extension AppModel {
    func setSort(_ mode: SortMode) {
        // Dasselbe Kriterium noch einmal dreht die Richtung um.
        ascending = mode == sortMode ? !ascending : mode.ascendingByDefault
        sortMode = mode
    }

    func children(of folder: Node) -> [Node] {
        if let cached = sortCache[folder.id], cached.count == folder.children.count { return cached }
        let sorted = sortNodes(folder.children, by: sortMode, ascending: ascending, details: details)
        sortCache[folder.id] = sorted
        return sorted
    }

    /// Lädt Datum, Art, Tags und Programm im Hintergrund.
    func loadDetails(of folder: Node) async {
        let missing = folder.children.filter { details[$0.id] == nil && $0.kind != .smallFiles }
            .map { (id: $0.id, path: $0.path, isFolder: $0.kind == .folder) }
        guard !missing.isEmpty else { return }
        let scanned = root?.id
        let loading = Task.detached { () -> [Node.ID: Details] in
            var loaded: [Node.ID: Details] = [:]
            for entry in missing {
                if Task.isCancelled { break }
                loaded[entry.id] = Details.load(entry.path, isFolder: entry.isFolder)
            }
            return loaded
        }
        let loaded = await withTaskCancellationHandler { await loading.value } onCancel: { loading.cancel() }
        guard scanned == root?.id else { return }
        sortCache[folder.id] = nil
        details.merge(loaded) { $1 }
    }

    /// Text der Zusatzspalte, passend zur Sortierung.
    func detailText(_ node: Node) -> String {
        guard let entry = details[node.id] else { return "" }
        func text(_ date: Date?) -> String { date.map { localDate($0, .numeric) } ?? "–" }
        switch sortMode {
        case .kind: return entry.kind ?? "–"
        case .app: return entry.app ?? "–"
        case .tags: return entry.tags.isEmpty ? "–" : entry.tags.joined(separator: ", ")
        case .opened: return text(entry.opened)
        case .added: return text(entry.added)
        case .created: return text(entry.created)
        case .name, .reversedName, .modified, .size: return text(entry.modified)
        }
    }

    var detailTitle: SortMode {
        [.name, .reversedName, .size].contains(sortMode) ? .modified : sortMode
    }

    func goUp() {
        guard let current = folder, let parent = current.parent else { return }
        folder = parent
        selectedNode = viewMode == .columns ? nil : current.id
    }

    /// In der Spaltenansicht öffnet ein Klick Ordner sofort, Dateien werden ausgewählt.
    func pickInColumn(_ node: Node) {
        if node.kind == .folder {
            folder = node
            selectedNode = nil
        } else {
            folder = node.parent
            selectedNode = node.id
        }
    }

    /// Der ausgewählte Eintrag. In Spalten ist das sonst der zuletzt geöffnete Ordner.
    var activeNode: Node? {
        guard let folder else { return nil }
        if let node = folder.children.first(where: { $0.id == selectedNode }) { return node }
        return viewMode == .columns && folder.parent != nil ? folder : nil
    }

    /// Pfeiltasten für alle Ansichten außer der Liste, die kann es selbst.
    func handleArrow(_ key: UInt16) -> Bool {
        let (left, right, down, up): (UInt16, UInt16, UInt16, UInt16) = (123, 124, 125, 126)
        guard [left, right, down, up].contains(key), page == .folders, let folder else { return false }
        switch viewMode {
        case .list:
            return false
        case .icons, .gallery, .map:
            let step = viewMode == .icons ? iconsPerRow : 1
            let offset = key == left ? -1 : key == right ? 1 : key == up ? -step : step
            let nodes = children(of: folder)
            guard !nodes.isEmpty else { return true }
            if let index = nodes.firstIndex(where: { $0.id == selectedNode }) {
                if nodes.indices.contains(index + offset) { selectedNode = nodes[index + offset].id }
            } else {
                selectedNode = nodes[0].id
            }
        case .columns:
            if key == right {
                if selectedNode == nil, let first = children(of: folder).first { pickInColumn(first) }
            } else if key == left {
                if selectedNode != nil { selectedNode = nil } else { goUp() }
            } else if let active = activeNode, let parent = active.parent {
                let nodes = children(of: parent)
                if let index = nodes.firstIndex(where: { $0 === active }) {
                    let next = index + (key == down ? 1 : -1)
                    if nodes.indices.contains(next) { pickInColumn(nodes[next]) }
                }
            } else if let first = children(of: folder).first {
                pickInColumn(first)
            }
        }
        return true
    }
}
