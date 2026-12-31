//claude
import SwiftUI

struct FolderPage: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if let folder = model.folder {
            VStack(spacing: 0) {
                HStack {
                    Button { model.goUp() } label: { Image(systemName: "chevron.left") }
                        .disabled(folder.parent == nil).help(t("Eine Ebene höher"))
                    Text(model.shortPath(folder.path)).lineLimit(1).truncationMode(.head)
                    Spacer()
                    Text(formatted(folder.size)).monospacedDigit()
                    CopyForAIButton(node: folder, hint: nil, showsText: true).id(folder.id)
                }
                .padding(10)
                Divider()
                switch model.viewMode {
                case .icons: IconsView(folder: folder)
                case .list: FolderListView(folder: folder)
                case .columns: ColumnsView(folder: folder)
                case .gallery: GalleryView(folder: folder)
                case .map: TreemapView(folder: folder)
                }
            }
            .task(id: folder.id) { await model.loadDetails(of: folder) }
            .navigationTitle(t("Alle Ordner"))
            .toolbar {
                Picker(t("Ansicht"), selection: $model.viewMode) {
                    ForEach(ViewMode.allCases) { mode in
                        Label(mode.title, systemImage: mode.symbol).tag(mode).help(t("Als %1", mode.title))
                    }
                }
                .pickerStyle(.segmented)
                SortMenu()
            }
        }
    }
}

struct SortMenu: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Menu { SortOptions() } label: {
            Label(t("Sortieren"), systemImage: "arrow.up.arrow.down")
        }
        .help(t("Sortiert nach: %1", model.sortMode.title))
    }
}

/// Kriterien und Richtung, für die Symbolleiste und die Menüleiste.
struct SortOptions: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Picker(t("Sortieren nach"), selection: Binding(get: { model.sortMode }, set: { model.setSort($0) })) {
            ForEach(SortMode.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.inline)
        Picker(t("Richtung"), selection: $model.ascending) {
            Text(t("Aufsteigend")).tag(true)
            Text(t("Absteigend")).tag(false)
        }
        .pickerStyle(.inline)
    }
}

/// Rechtsklick-Menü, in allen Ansichten gleich.
struct NodeMenu: View {
    @EnvironmentObject var model: AppModel
    let node: Node

    var body: some View {
        Button(t("Öffnen")) { model.open(node) }
        if node.kind != .smallFiles {
            Button(t("Vorschau")) { model.togglePreview(node.path) }
            Button(t("Für KI kopieren")) { model.copyForAI(node) }
            let path = node.path
            if model.exceptions.paths.contains(path) {
                Button(t("Wieder vorschlagen")) { model.allowAgain(path) }
            } else if node.parent != nil, !model.exceptions.paths.contains(where: { relative(path, to: $0) != nil }) {
                Button(t("Nie vorschlagen")) { model.exclude(path) }
            }
        }
        Button(t("Im Finder zeigen")) { model.reveal((node.kind == .smallFiles ? node.parent ?? node : node).path) }
    }
}

/// Klick wählt aus, Doppelklick öffnet, Rechtsklick zeigt das Menü.
private struct NodeActions: ViewModifier {
    @EnvironmentObject var model: AppModel
    let node: Node

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .onTapGesture { model.selectedNode = node.id }
            .simultaneousGesture(TapGesture(count: 2).onEnded { model.open(node) })
            .contextMenu { NodeMenu(node: node) }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(node.label)
    }
}

// MARK: Symbole

struct IconsView: View {
    @EnvironmentObject var model: AppModel
    let folder: Node
    private let cell: CGFloat = 116

    var body: some View {
        GeometryReader { area in
            let perRow = max(1, Int((area.size.width - 24) / (cell + 8)))
            ScrollViewReader { scroller in
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: perRow), spacing: 12) {
                        ForEach(model.children(of: folder)) { node in
                            iconCell(node).modifier(NodeActions(node: node)).id(node.id)
                        }
                    }
                    .padding(12)
                }
                .onChange(of: model.selectedNode) { _, new in if let new { scroller.scrollTo(new) } }
            }
            .onAppear { model.iconsPerRow = perRow }
            .onChange(of: perRow) { _, new in model.iconsPerRow = new }
        }
        .id(folder.id)
    }

    private func iconCell(_ node: Node) -> some View {
        let selected = model.selectedNode == node.id
        return VStack(spacing: 4) {
            Thumbnail(node: node, size: 64)
            Text(node.label).font(.callout).lineLimit(2).multilineTextAlignment(.center).truncationMode(.middle)
                .padding(.horizontal, 4)
                .background(selected ? Color.accentColor.opacity(0.35) : .clear, in: RoundedRectangle(cornerRadius: 4))
            Text(formatted(node.size)).font(.caption).foregroundStyle(.secondary)
        }
        .frame(width: cell, height: 124, alignment: .top)
        .overlay(alignment: .topLeading) { MarkBox(item: model.selectable(node)).padding(4) }
    }
}

// MARK: Liste

struct FolderListView: View {
    @EnvironmentObject var model: AppModel
    let folder: Node

    var body: some View {
        let nodes = model.children(of: folder)
        let biggest = Double(max(folder.children.map(\.size).max() ?? 1, 1))
        HStack(spacing: 10) {
            header(.name).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 56)
            header(model.detailTitle).frame(width: 150, alignment: .leading)
            header(.size).frame(width: 170, alignment: .trailing).padding(.trailing, 52)
        }
        .font(.caption).padding(.vertical, 5)
        Divider()
        List(nodes, selection: $model.selectedNode) { node in FolderRow(node: node, biggest: biggest) }
            .id(folder.id)
            .contextMenu(forSelectionType: Node.ID.self) { ids in
                if let node = nodes.first(where: { ids.contains($0.id) }) { NodeMenu(node: node) }
            } primaryAction: { ids in
                if let node = nodes.first(where: { ids.contains($0.id) }) { model.open(node) }
            }
    }

    private func header(_ mode: SortMode) -> some View {
        Button { model.setSort(mode) } label: {
            HStack(spacing: 3) {
                Text(mode.title)
                if model.sortMode == mode { Image(systemName: model.ascending ? "chevron.up" : "chevron.down") }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(model.sortMode == mode ? .primary : .secondary)
    }
}

struct FolderRow: View {
    @EnvironmentObject var model: AppModel
    let node: Node
    let biggest: Double

    var body: some View {
        HStack(spacing: 10) {
            MarkBox(item: model.selectable(node))
            NodeSymbol(node: node)
            Text(node.label).lineLimit(1).truncationMode(.middle)
            if node.unreadable { Text(t("nicht lesbar")).font(.caption).foregroundStyle(.secondary) }
            Spacer(minLength: 4)
            Text(model.detailText(node)).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                .frame(width: 150, alignment: .leading)
            ProgressView(value: min(Double(node.size), biggest), total: biggest).frame(width: 80)
            Text(formatted(node.size)).monospacedDigit().frame(width: 80, alignment: .trailing)
            Button { model.open(node) } label: {
                Image(systemName: node.kind == .folder ? "chevron.right" : node.kind == .file ? "eye" : "chevron.down")
                    .frame(width: 26, height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(t("Öffnen"))
            .help(node.kind == .folder ? t("Ordner öffnen") : node.kind == .file ? t("Ansehen") : t("Einzeln auflisten"))
        }
    }
}

struct NodeSymbol: View {
    let node: Node

    var body: some View {
        Image(systemName: node.unreadable ? "lock" : node.kind == .folder ? "folder.fill"
              : node.kind == .file ? "doc" : "doc.on.doc")
            .frame(width: 20).foregroundStyle(node.kind == .folder ? Color.accentColor : .secondary)
    }
}

// MARK: Spalten

struct ColumnsView: View {
    @EnvironmentObject var model: AppModel
    let folder: Node

    var body: some View {
        ScrollViewReader { scroller in
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(chain) { column in
                        ColumnView(column: column, opened: opened(in: column)).frame(width: 250).id(column.id)
                        Divider()
                    }
                    if let file = folder.children.first(where: { $0.id == model.selectedNode }) {
                        InfoView(node: file, size: 180).frame(width: 260).id("info")
                    }
                }
                .frame(maxHeight: .infinity)
            }
            .onAppear { scroller.scrollTo(folder.id, anchor: .trailing) }
            .onChange(of: folder.id) { _, new in scroller.scrollTo(new, anchor: .trailing) }
            .onChange(of: model.selectedNode) { _, new in if new != nil { scroller.scrollTo("info", anchor: .trailing) } }
        }
    }

    /// Alle Ordner vom Startordner bis zum geöffneten.
    private var chain: [Node] {
        var result: [Node] = []
        var node: Node? = folder
        while let current = node {
            result.insert(current, at: 0)
            node = current.parent
        }
        return result
    }

    private func opened(in column: Node) -> Node.ID? {
        if column === folder { return model.selectedNode }
        return chain.first { $0.parent === column }?.id
    }
}

struct ColumnView: View {
    @EnvironmentObject var model: AppModel
    let column: Node
    let opened: Node.ID?

    var body: some View {
        ScrollViewReader { scroller in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(model.children(of: column)) { node in row(node).id(node.id) }
                }
                .padding(4)
            }
            .onAppear { if let opened { scroller.scrollTo(opened) } }
            .onChange(of: opened) { _, new in if let new { scroller.scrollTo(new) } }
        }
        .task(id: column.id) { await model.loadDetails(of: column) }
    }

    private func row(_ node: Node) -> some View {
        HStack(spacing: 6) {
            MarkBox(item: model.selectable(node))
            HStack(spacing: 6) {
                NodeSymbol(node: node)
                Text(node.label).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 2)
                Text(formatted(node.size)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                    .opacity(node.kind == .folder ? 1 : 0)
            }
            .contentShape(Rectangle())
            .onTapGesture { model.pickInColumn(node) }
            .simultaneousGesture(TapGesture(count: 2).onEnded { if node.kind != .folder { model.open(node) } })
        }
        .padding(.horizontal, 6).padding(.vertical, 4)
        .background(opened == node.id ? Color.accentColor.opacity(0.25) : .clear, in: RoundedRectangle(cornerRadius: 5))
        .contextMenu { NodeMenu(node: node) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(node.label)
    }
}

// MARK: Galerie

struct GalleryView: View {
    @EnvironmentObject var model: AppModel
    let folder: Node

    var body: some View {
        let nodes = model.children(of: folder)
        let current = nodes.first { $0.id == model.selectedNode } ?? nodes.first
        VStack(spacing: 0) {
            if let current {
                GeometryReader { area in
                    InfoView(node: current, size: max(80, min(area.size.height - 120, area.size.width - 40, 420)))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                Text(t("Der Ordner ist leer.")).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            ScrollViewReader { scroller in
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 6) {
                        ForEach(nodes) { node in
                            Thumbnail(node: node, size: 56).padding(5)
                                .background(node === current ? Color.accentColor.opacity(0.3) : .clear,
                                            in: RoundedRectangle(cornerRadius: 6))
                                .overlay(alignment: .topLeading) {
                                    if model.marked.contains(node.path) {
                                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint)
                                    }
                                }
                                .modifier(NodeActions(node: node)).help(node.label).id(node.id)
                        }
                    }
                    .padding(.horizontal, 10)
                }
                .frame(height: 84)
                .onChange(of: model.selectedNode) { _, new in if let new { scroller.scrollTo(new, anchor: .center) } }
            }
        }
        .id(folder.id)
        .onAppear { if model.activeNode == nil { model.selectedNode = nodes.first?.id } }
    }
}

/// Große Vorschau mit Angaben, für Galerie und Spalten.
struct InfoView: View {
    @EnvironmentObject var model: AppModel
    let node: Node
    let size: CGFloat

    var body: some View {
        let details = model.details[node.id]
        VStack(spacing: 8) {
            Thumbnail(node: node, size: size).id(node.id)
                .onTapGesture(count: 2) { model.open(node) }
            HStack {
                MarkBox(item: model.selectable(node))
                Text(node.label).font(.headline).lineLimit(2).truncationMode(.middle)
            }
            Text([details?.kind, formatted(node.size)].compactMap { $0 }.joined(separator: ", "))
                .foregroundStyle(.secondary)
            if let modified = details?.modified {
                Text(t("Geändert: %1", localDate(modified, .long))).font(.callout).foregroundStyle(.secondary)
            }
            if let tags = details?.tags, !tags.isEmpty {
                Text(t("Tags: %1", tags.joined(separator: ", "))).font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(12)
    }
}
