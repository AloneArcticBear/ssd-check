//claude
import SwiftUI

/// Speicher als Bild: Je größer die Fläche, desto mehr Platz belegt der Eintrag.
struct TreemapView: View {
    @EnvironmentObject var model: AppModel
    let folder: Node
    private let limit = 60

    private enum Meaning: CaseIterable {
        case safe, check, locked, folder, file

        var color: Color {
            switch self {
            case .safe: return .green
            case .check: return .orange
            case .locked: return .gray
            case .folder: return .blue
            case .file: return .purple
            }
        }
        var title: String {
            switch self {
            case .safe: return t("Sicher löschbar")
            case .check: return t("Erst prüfen")
            case .locked: return t("Gesperrt")
            case .folder: return t("Ordner")
            case .file: return t("Dateien")
            }
        }
    }

    var body: some View {
        let nodes = folder.children.filter { $0.size > 0 }.sorted { $0.size > $1.size }
        let shown = Array(nodes.prefix(limit))
        let rest = nodes.dropFirst(limit).reduce(Int64(0)) { $0 + $1.size }
        VStack(spacing: 0) {
            if nodes.isEmpty {
                Text(t("Der Ordner ist leer.")).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { area in
                    // Der Rest kommt ans Ende, auch wenn er größer ist als das letzte Rechteck.
                    let frames = treemap(shown.map { Double($0.size) } + (rest > 0 ? [Double(rest)] : []), in: CGRect(origin: .zero, size: area.size))
                    ZStack(alignment: .topLeading) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { index, node in
                            tile(node, frames[index])
                        }
                        if rest > 0, let frame = frames.last {
                            RoundedRectangle(cornerRadius: 4).fill(.quaternary).padding(1)
                                .overlay { label(t("%1 weitere", nodes.count - limit), rest, frame.size) }
                                .frame(width: frame.width, height: frame.height).offset(x: frame.minX, y: frame.minY)
                                .help(t("%1 weitere", nodes.count - limit) + ", " + formatted(rest))
                        }
                    }
                }
                .padding(8)
            }
            HStack(spacing: 14) {
                ForEach(Meaning.allCases, id: \.self) { meaning in
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 2).fill(meaning.color.opacity(0.55)).frame(width: 11, height: 11)
                        Text(meaning.title)
                    }
                }
                Spacer()
                Text(t("Klick öffnet einen Ordner, der Pfeil oben links führt zurück."))
            }
            .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 10).padding(.bottom, 8)
        }
        .id(folder.id)
    }

    private func meaning(_ node: Node, _ item: Suggestion) -> Meaning {
        if item.category != .own { return item.safe ? .safe : .check }
        if node.unreadable || (node.kind != .smallFiles && !isContainer(item.path, home: model.home) && !model.marked.covers(item.path) && model.lockReason(item) != nil) { return .locked }
        return node.kind == .folder ? .folder : .file
    }

    private func press(_ node: Node) {
        if node.kind == .folder && !node.children.isEmpty { model.open(node) } else { model.selectedNode = node.id }
    }

    private func tile(_ node: Node, _ frame: CGRect) -> some View {
        let item = model.selectable(node)
        let color = meaning(node, item).color
        let marked = model.marked.contains(item.path) || model.marked.covers(item.path)
        let selected = model.selectedNode == node.id
        return RoundedRectangle(cornerRadius: 4).fill(color.opacity(0.35))
            .overlay { inner(node, frame.size, color) }
            .overlay { label(node.label, node.size, frame.size) }
            .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(marked || selected ? Color.accentColor : color.opacity(0.6), lineWidth: marked || selected ? 3 : 1) }
            .contentShape(Rectangle())
            .onTapGesture { press(node) }
            .simultaneousGesture(TapGesture(count: 2).onEnded { if node.kind != .folder { model.open(node) } })
            .accessibilityElement().accessibilityLabel(node.label + ", " + formatted(node.size)).accessibilityAddTraits(.isButton)
            .accessibilityAction { press(node) }
            .overlay(alignment: .topLeading) {
                if frame.width > 54, frame.height > 34 { MarkBox(item: item).padding(5) }
            }
            .padding(1)
            .contextMenu { NodeMenu(node: node) }
            .help(node.label + ", " + formatted(node.size))
            .frame(width: max(0, frame.width), height: max(0, frame.height)).offset(x: frame.minX, y: frame.minY)
    }

    /// Zeigt in großen Ordnern schon an, wie sie innen aufgeteilt sind.
    @ViewBuilder private func inner(_ node: Node, _ size: CGSize, _ color: Color) -> some View {
        if node.kind == .folder, size.width > 120, size.height > 90 {
            let sizes = node.children.map { Double($0.size) }.filter { $0 > 0 }.sorted(by: >).prefix(40)
            Canvas { context, area in
                let place = CGRect(origin: .zero, size: area).insetBy(dx: 3, dy: 3)
                for frame in treemap(Array(sizes), in: place) where frame.width > 3 && frame.height > 3 {
                    context.stroke(Path(roundedRect: frame.insetBy(dx: 1, dy: 1), cornerRadius: 2), with: .color(color.opacity(0.35)))
                }
            }
            .allowsHitTesting(false)
        }
    }

    @ViewBuilder private func label(_ name: String, _ bytes: Int64, _ size: CGSize) -> some View {
        if size.width > 70, size.height > 44 {
            VStack(spacing: 1) {
                Text(name).font(.callout.bold()).lineLimit(size.height > 80 ? 2 : 1).truncationMode(.middle)
                Text(formatted(bytes)).font(.caption).monospacedDigit()
            }
            .multilineTextAlignment(.center).padding(.horizontal, 6).padding(.top, 6)
            .allowsHitTesting(false)
        }
    }
}
